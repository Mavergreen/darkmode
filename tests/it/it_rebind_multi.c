/* Proof that ds_rebind_symbol serves several symbols at once: each rebinding
   reaches the images already loaded and an image loaded later, and a later
   rebinding does not take over an earlier one's slots.
   Last line: REBIND-MULTI OK / REBIND-MULTI FAIL. Usage: it_rebind_multi [late.dylib] */
#include "ds_rebind.h"
#include <dlfcn.h>
#include <stdio.h>
#include <unistd.h>

static int g_fail;
static void expect(const char *label, int ok) {
    printf("%-60s %s\n", label, ok ? "ok" : "FAIL");
    if (!ok) g_fail = 1;
}
static pid_t my_pid(void) { return 11111; }
static pid_t my_ppid(void) { return 22222; }

int main(int argc, char **argv) {
    const char *late = argc > 1 ? argv[1] : "./it_rebind_late.dylib";
    ds_rebind_symbol("getpid", (void *)my_pid);
    ds_rebind_symbol("getppid", (void *)my_ppid);
    expect("loaded image: the first symbol", getpid() == 11111);
    expect("loaded image: the second symbol", getppid() == 22222);
    void *h = dlopen(late, RTLD_NOW);
    int (*lp)(void) = h ? (int (*)(void))dlsym(h, "late_pid") : NULL;
    int (*lpp)(void) = h ? (int (*)(void))dlsym(h, "late_ppid") : NULL;
    if (!lp || !lpp) printf("dlopen %s: %s\n", late, dlerror());
    expect("later image: the first symbol", lp && lp() == 11111);
    expect("later image: the second symbol", lpp && lpp() == 22222);
    puts(g_fail ? "REBIND-MULTI FAIL" : "REBIND-MULTI OK");
    return g_fail;
}
