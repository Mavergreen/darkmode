#ifndef DS_SEGMENT_H
#define DS_SEGMENT_H
/* Segmented controls' labels: NSSegmentedCell picks each label's look from
   -interiorBackgroundStyleForSegment:. Textured segments (TextEdit's B/I/U)
   answer "raised", an embossed dark label made for a light face. While
   active, a light or raised answer becomes "dark" (a light label), as host
   DarkAqua draws them. Pure C via the objc runtime (GC-neutral); idempotent. */
void ds_segment_install(void);
#endif
