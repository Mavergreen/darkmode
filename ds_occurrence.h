#ifndef DS_OCCURRENCE_H
#define DS_OCCURRENCE_H
/* Calendar's week-view event boxes: CalendarDraw's
   +[CalDrawImageRendering cachedImageForOccurrenceColor:options:] renders
   each as a pale tile of its calendar colour with a darker border, set as
   the box's layer contents; +[CalDrawMonthOccurrence backgroundImageForColor:
   ...] the month view's bars, which a switch refreshes and puts on their
   layers (CalUIDotOccurrence: refreshAppearance, then updateLayer). While active it answers a copy with every pixel's
   lightness inverted, hue and alpha kept (ds_adaptive_remap): a dark fill, a
   light border. The copy is made once per tile and kept on it. Inert where
   the class is absent; idempotent. The week view's hour lines
   (CalUIDayLayerGridlineView's -_backgroundColor, a pattern) come back remapped
   the same way, made once per pattern, kept; and so do its white
   faders (named images a CalUILayerBackedView shows from its _image ivar). Pure C via the objc runtime (GC-neutral). */
void ds_occurrence_install(void);
/* After a switch: mark the views whose image it replaces for redisplay. */
void ds_occurrence_apply(void);
#endif
