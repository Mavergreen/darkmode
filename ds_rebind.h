#ifndef DS_REBIND_H
#define DS_REBIND_H

/* Minimal first-party symbol rebinder (fishhook-style) for x86_64 Mach-O.
   Rebinds one C symbol's lazy/non-lazy pointer entries to `replacement` across
   every currently-loaded image AND every image loaded afterward. Needed because
   we are dlopen'd into System Preferences AFTER launch (via SIMBL), so dyld's
   __DATA,__interpose mechanism — which only applies at insert time — is too late.

   Up to 16 symbols, each called for once; every image loaded later gets all of
   them. Call from load-time setup on one thread (the constructor). */
int ds_rebind_symbol(const char *name, void *replacement);

#endif
