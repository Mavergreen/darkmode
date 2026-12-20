#ifndef DS_WEBVIEW_H
#define DS_WEBVIEW_H
/* Web content in listed apps (Dictionary's entries): while active, each
   listed web view's preferences carry a user style sheet that shows the
   page dark; inactive, its own style-sheet settings come back. Native
   Mojave darkens Dictionary's entries; Safari's pages stay as they are, so
   only listed classes. WebKit by name through the runtime: no link.
   Call on each switch. */
void ds_webview_apply(void);
#endif
