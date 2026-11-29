#include "ds_rebind.h"

#include <mach-o/dyld.h>
#include <mach-o/loader.h>
#include <mach-o/nlist.h>
#include <string.h>
#include <stdint.h>

/* The rebindings we service: every image, loaded now or later, gets all of
   them. Added to only from load-time setup (the payload's constructor, on the
   main thread); an entry is complete before the count that publishes it. */
#define MAX_REBINDINGS 16
static struct { const char *name; void *replacement; } g_rb[MAX_REBINDINGS];   /* name WITHOUT leading underscore */
static volatile unsigned g_nrb;
static int g_registered;

/* Rewrite matching entries in one symbol-pointer section. */
static void ds_rebind_section(intptr_t slide,
                              const struct section_64 *sect,
                              const uint32_t *indirect_symtab,
                              const struct nlist_64 *symtab,
                              const char *strtab) {
    const uint32_t *indirect = indirect_symtab + sect->reserved1;
    void **ptrs = (void **)((uintptr_t)slide + sect->addr);
    size_t count = sect->size / sizeof(void *);
    for (size_t i = 0; i < count; i++) {
        uint32_t symidx = indirect[i];
        if (symidx == INDIRECT_SYMBOL_ABS || symidx == INDIRECT_SYMBOL_LOCAL ||
            symidx == (INDIRECT_SYMBOL_ABS | INDIRECT_SYMBOL_LOCAL)) {
            continue;
        }
        uint32_t strx = symtab[symidx].n_un.n_strx;
        const char *sym = strtab + strx;
        /* Mach-O C symbols carry a leading underscore. */
        if (sym[0] != '_') continue;
        unsigned n = g_nrb;
        for (unsigned r = 0; r < n; r++)
            if (strcmp(sym + 1, g_rb[r].name) == 0) { ptrs[i] = g_rb[r].replacement; break; }
    }
}

/* Rebind matching symbol pointers in a single image. */
static void ds_rebind_image(const struct mach_header *mh, intptr_t slide) {
    const struct mach_header_64 *header = (const struct mach_header_64 *)mh;
    if (header->magic != MH_MAGIC_64) return;

    struct symtab_command *symtab_cmd = NULL;
    struct dysymtab_command *dysymtab_cmd = NULL;
    const struct segment_command_64 *linkedit_seg = NULL;

    uintptr_t cursor = (uintptr_t)header + sizeof(struct mach_header_64);
    for (uint32_t i = 0; i < header->ncmds; i++) {
        struct load_command *lc = (struct load_command *)cursor;
        if (lc->cmd == LC_SEGMENT_64) {
            struct segment_command_64 *seg = (struct segment_command_64 *)lc;
            if (strcmp(seg->segname, SEG_LINKEDIT) == 0) linkedit_seg = seg;
        } else if (lc->cmd == LC_SYMTAB) {
            symtab_cmd = (struct symtab_command *)lc;
        } else if (lc->cmd == LC_DYSYMTAB) {
            dysymtab_cmd = (struct dysymtab_command *)lc;
        }
        cursor += lc->cmdsize;
    }
    if (!symtab_cmd || !dysymtab_cmd || !linkedit_seg) return;

    uintptr_t linkedit_base =
        (uintptr_t)slide + linkedit_seg->vmaddr - linkedit_seg->fileoff;
    const struct nlist_64 *symtab =
        (const struct nlist_64 *)(linkedit_base + symtab_cmd->symoff);
    const char *strtab = (const char *)(linkedit_base + symtab_cmd->stroff);
    const uint32_t *indirect_symtab =
        (const uint32_t *)(linkedit_base + dysymtab_cmd->indirectsymoff);

    cursor = (uintptr_t)header + sizeof(struct mach_header_64);
    for (uint32_t i = 0; i < header->ncmds; i++) {
        struct load_command *lc = (struct load_command *)cursor;
        if (lc->cmd == LC_SEGMENT_64) {
            struct segment_command_64 *seg = (struct segment_command_64 *)lc;
            if (strcmp(seg->segname, SEG_DATA) == 0) {
                struct section_64 *sects = (struct section_64 *)
                    ((uintptr_t)seg + sizeof(struct segment_command_64));
                for (uint32_t s = 0; s < seg->nsects; s++) {
                    uint32_t type = sects[s].flags & SECTION_TYPE;
                    if (type == S_LAZY_SYMBOL_POINTERS ||
                        type == S_NON_LAZY_SYMBOL_POINTERS) {
                        ds_rebind_section(slide, &sects[s],
                                          indirect_symtab, symtab, strtab);
                    }
                }
            }
        }
        cursor += lc->cmdsize;
    }
}

/* dyld invokes this for every already-loaded image immediately on registration,
   and for every image loaded later — so one registration covers both. */
static void ds_added_image(const struct mach_header *mh, intptr_t slide) {
    ds_rebind_image(mh, slide);
}

int ds_rebind_symbol(const char *name, void *replacement) {
    if (g_nrb >= MAX_REBINDINGS) return -1;
    g_rb[g_nrb].name = name;
    g_rb[g_nrb].replacement = replacement;
    __sync_synchronize();
    g_nrb = g_nrb + 1;
    if (!g_registered) {   /* dyld calls back for every loaded image now, and for every later one */
        g_registered = 1;
        _dyld_register_func_for_add_image(ds_added_image);
    } else {               /* the images already loaded, for this rebinding */
        for (uint32_t k = 0; k < _dyld_image_count(); k++)
            ds_rebind_image(_dyld_get_image_header(k), _dyld_get_image_vmaddr_slide(k));
    }
    return 0;
}
