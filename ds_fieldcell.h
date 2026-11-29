#ifndef DS_FIELDCELL_H
#define DS_FIELDCELL_H

/* Text-field cells whose 10.9 look doesn't come from system colours:
   - a text-field cell's literal white background (AppKit's own in secure
     fields, a nib's archived one elsewhere): while drawing dark it is drawn
     as textBackgroundColor (as native Dark Mode does for secure fields);
   - NSTokenAttachmentCell's pill is image/gradient based: while drawing dark
     it is drawn as a dark-blue capsule (brighter when selected).
   - NSTableHeaderCell's sort arrow is a dark-grey image: while drawing dark
     it is drawn as a light triangle (native secondary-label white).
   All gated by ds_syscolor_resolving(). Pure C + objc runtime. Idempotent. */
void ds_fieldcell_install(void);

/* Whether a text-field cell draws its background with a stored literal white
   (which we draw dark): its literal dark text must then be drawn light. */
#include <objc/objc.h>
int ds_fieldcell_on_literal_white(id cell);

#endif
