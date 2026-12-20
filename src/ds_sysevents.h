/* platform: macOS-only -- the payload, in System Events on 10.9 */
#ifndef DS_SYSEVENTS_H
#define DS_SYSEVENTS_H

/* Mojave's `dark mode` in System Events (com.apple.systemevents), for
   scripts compiled on Mojave: `tell application "System Events" to tell
   appearance preferences to set dark mode to true` sends property thme of
   appearance preferences, and here it gets and sets the mode. A class
   extension of 10.9's `appearance preferences object` (apro),
   resources/darkmode-systemevents.sdef in a bundle of its own inside
   DarkMode.bundle, puts the property in the running scripting registry,
   under Mojave's code, once System Events has finished launching; its getter and setter, added to
   AppearanceScripting (Appearance.prefPane's Appearance.scripting bundle)
   when that class exists, read the mode and set it by hand (dm_set_mode:
   Auto turns off). 10.9's AppleScript still cannot compile the term: it
   reads System Events' terms from its static SystemEvents.sdef, never from
   the running process; on 10.9 it is `«property thme»`, or the helper's
   own dictionary. Pure C over the Objective-C runtime, GC-neutral. */

/* Called once, in System Events, on the main thread. */
void ds_sysevents_install(void);

#endif
