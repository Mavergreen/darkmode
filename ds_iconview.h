#ifndef DS_ICONVIEW_H
#define DS_ICONVIEW_H
/* Dark ImageKit browser views: Finder's icon view (TIconView, an
   IKImageBrowserView subclass). ImageKit draws its background from the
   view's IKImageBrowserBackgroundColorKey attribute and its icon titles from
   -[IKIconCell titleAttributesForSettings:clip:], neither of which asks
   NSColor's system colours, so the syscolor hooks never reach them.
   ds_iconview_install() hooks both (idempotent; a no-op until ImageKit is
   loaded); ds_iconview_apply() re-applies the background to existing views
   in the current mode. Pure C via the objc runtime (GC-neutral). */
void ds_iconview_install(void);
void ds_iconview_apply(void);
#endif
