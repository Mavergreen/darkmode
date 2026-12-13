CC = clang
ARCH = -arch x86_64
CFLAGS = $(ARCH) -Wall -Werror=implicit-function-declaration -O2 -fPIC   # an undeclared call returns int: a pointer cut in half
CF = -framework CoreFoundation -framework ApplicationServices
COCOA = -framework Cocoa

PAYLOAD_SRC = darkmode_payload.c ds_menubar.c ds_statusitems.c ds_dock.c ds_core.c ds_rebind.c ds_paint.c ds_textcolor.c ds_toggle.c ds_listbg.c ds_titlebar.c ds_coverage.c ds_remap.c ds_textview.c ds_color.c ds_syscolor.c ds_fieldcell.c ds_iconview.c ds_appviews.c ds_scroller.c ds_segment.c ds_layerbg.c ds_occurrence.c ds_webview.c ds_params.c ds_role.c ds_refresh.c
PAYLOAD_HDR = ds_core.h ds_menubar.h ds_statusitems.h ds_dock.h ds_rebind.h ds_paint.h ds_textcolor.h ds_palette.h ds_toggle.h ds_listbg.h ds_titlebar.h ds_coverage.h ds_remap.h ds_textview.h ds_color.h ds_syscolor.h ds_fieldcell.h ds_iconview.h ds_appviews.h ds_scroller.h ds_segment.h ds_layerbg.h ds_occurrence.h ds_webview.h ds_params.h ds_role.h ds_refresh.h

all: darkmode.dylib sanity_checks it_rebind it_textcolor it_reference it_covreport it_textview it_inspector it_listbg it_syscolor it_textfield it_earlyload it_iconview it_titlebar it_appviews it_layerbg it_redraw it_switch it_textlayer it_titletext it_buttonimage it_viewtree it_occurrence it_webview gates/test_gate it_catalogue darkmode proof/records it_params it_system test_menubar it_menubar it_rebind_multi it_rebind_late.dylib test_statusitems it_statusitems test_dock it_dock

# The payload MIP loads into each app — pure C, GC-neutral, self-gated.
darkmode.dylib: $(PAYLOAD_SRC) $(PAYLOAD_HDR)
	$(CC) $(CFLAGS) -dynamiclib -install_name @rpath/darkmode.dylib $(CF) -lobjc -o $@ $(PAYLOAD_SRC)
	@if otool -l $@ | grep -qi imageinfo; then echo "GC CHECK FAILED: __objc_imageinfo present"; exit 1; else echo "GC-neutral OK"; fi

sanity_checks: sanity_checks.c ds_core.c ds_paint.c ds_coverage.c ds_remap.c ds_role.c ds_role.h ds_core.h ds_paint.h ds_palette.h ds_coverage.h ds_remap.h
	$(CC) $(CFLAGS) $(CF) -lobjc -o $@ sanity_checks.c ds_core.c ds_paint.c ds_coverage.c ds_remap.c ds_role.c

it_rebind_multi: it_rebind_multi.c ds_rebind.c ds_rebind.h
	$(CC) $(CFLAGS) -o $@ it_rebind_multi.c ds_rebind.c

it_rebind_late.dylib: it_rebind_late.c
	$(CC) $(CFLAGS) -dynamiclib -o $@ it_rebind_late.c

it_rebind: it_rebind.m ds_rebind.c ds_core.c $(PAYLOAD_HDR)
	$(CC) $(CFLAGS) -Wl,-undefined,dynamic_lookup $(COCOA) $(CF) -o $@ it_rebind.m ds_rebind.c ds_core.c

it_textcolor: it_textcolor.m ds_textcolor.c ds_color.c ds_color.h ds_paint.c ds_coverage.c ds_textcolor.h ds_paint.h ds_palette.h ds_coverage.h
	$(CC) $(CFLAGS) $(COCOA) -o $@ it_textcolor.m ds_textcolor.c ds_color.c ds_paint.c ds_coverage.c

it_textview: it_textview.m ds_textview.c ds_syscolor.c ds_color.c ds_remap.c ds_paint.c ds_coverage.c ds_textview.h ds_syscolor.h ds_remap.h ds_paint.h ds_palette.h ds_coverage.h
	$(CC) $(CFLAGS) $(COCOA) -o $@ it_textview.m ds_textview.c ds_syscolor.c ds_color.c ds_remap.c ds_paint.c ds_coverage.c

it_syscolor: it_syscolor.m ds_syscolor.c ds_listbg.c ds_color.c ds_paint.c ds_coverage.c ds_syscolor.h ds_listbg.h ds_color.h ds_paint.h ds_palette.h
	$(CC) $(CFLAGS) $(COCOA) -o $@ it_syscolor.m ds_syscolor.c ds_listbg.c ds_color.c ds_paint.c ds_coverage.c

gates/vm/viewtree.dylib: gates/vm/viewtree.m
	$(CC) $(ARCH) -Wall -O2 -dynamiclib -framework Cocoa -framework QuartzCore -o $@ gates/vm/viewtree.m

it_viewtree: it_viewtree.m ds_coverage.c ds_coverage.h gates/vm/viewtree.dylib
	$(CC) $(CFLAGS) $(COCOA) -framework QuartzCore -o $@ it_viewtree.m ds_coverage.c

it_occurrence: it_occurrence.m it_fixes.h it_grab.h ds_occurrence.c ds_occurrence.h ds_remap.c ds_remap.h ds_color.c ds_paint.c ds_coverage.c ds_paint.h ds_palette.h ds_params.c ds_params.h ds_rebind.c ds_rebind.h
	$(CC) $(CFLAGS) $(COCOA) -DDS_PARAMS_TEST=1 -o $@ it_occurrence.m ds_occurrence.c ds_remap.c ds_color.c ds_paint.c ds_coverage.c ds_params.c ds_rebind.c -framework QuartzCore

it_textlayer: it_textlayer.m it_grab.h it_fixes.h darkmode.dylib
	$(CC) $(CFLAGS) $(COCOA) -o $@ it_textlayer.m

it_titletext: it_titletext.m it_grab.h darkmode.dylib
	$(CC) $(CFLAGS) $(COCOA) -o $@ it_titletext.m
it_buttonimage: it_buttonimage.m it_grab.h darkmode.dylib
	$(CC) $(CFLAGS) $(COCOA) -o $@ it_buttonimage.m

it_redraw: it_redraw.m it_fixes.h darkmode.dylib
	$(CC) $(CFLAGS) $(COCOA) -framework QuartzCore -o $@ it_redraw.m

it_switch: it_switch.m it_grab.h it_fixes.h darkmode.dylib
	$(CC) $(CFLAGS) $(COCOA) -framework QuartzCore -o $@ it_switch.m

it_textfield: it_textfield.m darkmode.dylib
	$(CC) $(CFLAGS) -fobjc-arc $(COCOA) -o $@ it_textfield.m

it_iconview: it_iconview.m ds_iconview.c ds_iconview.h ds_color.c ds_paint.c ds_coverage.c ds_paint.h ds_palette.h
	$(CC) $(CFLAGS) $(COCOA) -framework Quartz -o $@ it_iconview.m ds_iconview.c ds_color.c ds_paint.c ds_coverage.c

it_titlebar: it_titlebar.m ds_titlebar.c ds_titlebar.h ds_paint.c ds_coverage.c ds_paint.h ds_palette.h
	$(CC) $(CFLAGS) $(COCOA) -framework QuartzCore -o $@ it_titlebar.m ds_titlebar.c ds_paint.c ds_coverage.c

it_webview: it_webview.m it_fixes.h ds_webview.c ds_webview.h ds_remap.c ds_remap.h ds_color.c ds_paint.c ds_coverage.c ds_paint.h ds_palette.h ds_params.c ds_params.h
	$(CC) $(CFLAGS) $(COCOA) -framework WebKit -o $@ it_webview.m ds_webview.c ds_remap.c ds_color.c ds_paint.c ds_coverage.c ds_params.c

it_layerbg: it_layerbg.m it_fixes.h ds_layerbg.c ds_layerbg.h ds_remap.c ds_remap.h ds_color.c ds_paint.c ds_coverage.c ds_paint.h ds_palette.h ds_params.c ds_params.h ds_role.c ds_role.h
	$(CC) $(CFLAGS) $(COCOA) -framework QuartzCore -o $@ it_layerbg.m ds_layerbg.c ds_remap.c ds_color.c ds_paint.c ds_coverage.c ds_params.c ds_role.c

it_appviews: it_appviews.m ds_appviews.c ds_appviews.h ds_layerbg.c ds_layerbg.h ds_occurrence.c ds_occurrence.h ds_rebind.c ds_rebind.h ds_fieldcell.c ds_fieldcell.h ds_syscolor.c ds_color.c ds_remap.c ds_remap.h ds_paint.c ds_coverage.c ds_paint.h ds_palette.h ds_params.c ds_params.h ds_role.c ds_role.h
	$(CC) $(CFLAGS) $(COCOA) -framework QuartzCore -o $@ it_appviews.m ds_appviews.c ds_layerbg.c ds_occurrence.c ds_rebind.c ds_fieldcell.c ds_syscolor.c ds_color.c ds_remap.c ds_paint.c ds_coverage.c ds_params.c ds_role.c


GATES_SRC = gates/gate.m gates/harness.m gates/catalogue.m gates/pinned.m
GATES_HDR = gates/gate.h gates/catalogue.h
it_catalogue: it_catalogue.m $(GATES_SRC) $(GATES_HDR) darkmode.dylib
	$(CC) $(CFLAGS) -fno-objc-arc $(COCOA) -Igates -o $@ it_catalogue.m $(GATES_SRC)

gates/test_gate: gates/test_gate.m gates/gate.m gates/gate.h
	$(CC) $(CFLAGS) -fno-objc-arc $(COCOA) -Igates -o $@ gates/test_gate.m gates/gate.m


it_earlyload: it_earlyload.m ds_toggle.h darkmode.dylib
	$(CC) $(CFLAGS) -fobjc-arc $(COCOA) -o $@ it_earlyload.m

# The payload as a MIP bundle; filter keys come from targets.conf.
# proof/apps itself: a record removed changes the directory, so the bundle is remade.
# The records are checked first: a record the gate refuses never reaches a bundle.
DarkMode.bundle: darkmode.dylib targets.conf mipbundle.sh proof/records proof/fixes.json proof/apps $(wildcard proof/apps/*.json)
	@ref=`ls gates/reference/macos-*.txt 2>/dev/null | tail -1`; aref=`ls gates/reference/apps-macos-*.txt 2>/dev/null | tail -1`; \
	 $${RECORDS:-proof/records} check proof "$${ref:--}" --expect-apps gates/corpus $${aref:+--apps-reference "$$aref" --apps-bars proof/apps-bars.txt} > proof/.check.log \
	 || { cat proof/.check.log; rm -f proof/.check.log; exit 1; }; rm -f proof/.check.log
	sh mipbundle.sh darkmode.dylib targets.conf $@ proof

# One look-and-fix step on the VM, run from the host (see vmshot.sh):
#   make vmshot APP=com.apple.finder OPEN=~   [MODE=light]
vmshot:
	sh vmshot.sh $(APP) "$(OPEN)" $(MODE)

it_inspector: it_inspector.m $(PAYLOAD_SRC) $(PAYLOAD_HDR)
	$(CC) $(CFLAGS) $(COCOA) -o $@ it_inspector.m ds_textview.c ds_syscolor.c ds_textcolor.c ds_listbg.c ds_color.c ds_remap.c ds_paint.c ds_coverage.c

it_listbg: it_listbg.m ds_listbg.c ds_listbg.h ds_color.c ds_paint.c ds_paint.h ds_palette.h
	$(CC) $(CFLAGS) $(COCOA) -o $@ it_listbg.m ds_listbg.c ds_color.c ds_remap.c ds_paint.c ds_coverage.c

it_reference: it_reference.c ds_reference.c ds_reference.h
	$(CC) $(CFLAGS) -o $@ it_reference.c ds_reference.c

it_covreport: it_covreport.c reference/report/covreport.c ds_reference.c ds_reference.h
	$(CC) $(CFLAGS) -DCOVREPORT_NO_MAIN -I. -Ireference/report -o $@ it_covreport.c reference/report/covreport.c ds_reference.c

covreport: reference/report/covreport.c ds_reference.c ds_reference.h
	$(CC) $(CFLAGS) -I. -o $@ reference/report/covreport.c ds_reference.c

darkmode: darkmode.c ds_toggle.c ds_toggle.h
	$(CC) $(CFLAGS) -o $@ darkmode.c ds_toggle.c

check: proof/records it_params it_system test_menubar it_menubar test_statusitems it_statusitems test_dock it_rebind_multi it_rebind_late.dylib sanity_checks gates/test_gate it_catalogue it_rebind it_textcolor it_textview it_inspector it_listbg it_syscolor it_textfield it_earlyload it_iconview it_titlebar it_appviews it_layerbg it_redraw it_switch it_textlayer it_titletext it_buttonimage it_viewtree it_occurrence it_webview it_reference it_covreport
	./sanity_checks
	@out=`gates/test_gate 2>&1`; st=$$?; echo "$$out" | tail -1; [ $$st -eq 0 ] || { echo "$$out" | grep -v '^ok'; exit 1; }   # the gates: red fails make check
	@base=`./it_rebind`; hooked=`./it_rebind hook`; \
	 echo "rebind baseline=$$base hooked=$$hooked"; \
	 if [ "$$hooked" -lt `expr $$base - 50` ]; then echo "REBIND OK"; else echo "REBIND FAILED"; exit 1; fi
	@sh gates/suite.sh ./it_textcolor
	@sh gates/suite.sh ./it_textview
	@sh gates/suite.sh ./it_inspector
	@sh gates/suite.sh ./it_listbg
	@sh gates/suite.sh ./it_syscolor
	@sh gates/suite.sh ./it_textfield
	@sh gates/suite.sh ./it_earlyload
	@sh gates/suite.sh ./it_earlyload ./darkmode.dylib before-nsapp
	@sh gates/suite.sh ./it_iconview
	@sh gates/suite.sh ./it_titlebar
	@sh gates/suite.sh ./it_appviews
	@sh gates/suite.sh ./it_layerbg
	@sh gates/suite.sh ./it_redraw
	@sh gates/suite.sh ./it_switch
	@sh gates/suite.sh ./it_textlayer
	@sh gates/suite.sh ./it_titletext
	@sh gates/suite.sh ./it_buttonimage
	@sh gates/suite.sh ./it_viewtree
	@sh gates/suite.sh ./it_occurrence
	@sh gates/suite.sh ./it_webview
	@sh gates/suite.sh ./it_params
	@sh gates/suite.sh ./it_system
	@sh gates/suite.sh ./it_rebind_multi
	@sh gates/suite.sh ./test_menubar
	@sh gates/suite.sh ./test_statusitems
	@sh gates/suite.sh ./it_statusitems
	@sh gates/suite.sh ./test_dock
	@sh gates/suite.sh ./it_menubar
	@out=`./it_catalogue 2>&1`; st=$$?; echo "$$out" | tail -1; [ $$st -eq 0 ] || { echo "$$out" | grep -v '^ok'; exit 1; }   # the gates: red fails make check
	@sh gates/suite.sh sh it_mipbundle.sh
	@./it_reference
	@sh gates/suite.sh sh proof/test_records.sh
	@sh gates/suite.sh sh gates/test_artifacts_absent.sh
	@ref=`ls gates/reference/macos-*.txt 2>/dev/null | tail -1`; aref=`ls gates/reference/apps-macos-*.txt 2>/dev/null | tail -1`; \
	 proof/records check proof "$${ref:--}" --expect-apps gates/corpus $${aref:+--apps-reference "$$aref" --apps-bars proof/apps-bars.txt}   # the records, on 10.9 too
	@./it_covreport

test_menubar: test_menubar.c ds_menubar.c ds_menubar.h ds_statusitems.c ds_statusitems.h ds_rebind.c ds_rebind.h ds_params.c ds_params.h ds_palette.h
	$(CC) $(CFLAGS) $(CF) -o $@ test_menubar.c ds_menubar.c ds_statusitems.c ds_rebind.c ds_params.c -lobjc

test_statusitems: test_statusitems.c ds_statusitems.c ds_statusitems.h ds_menubar.c ds_menubar.h ds_rebind.c ds_params.c ds_palette.h
	$(CC) $(CFLAGS) $(CF) -o $@ test_statusitems.c ds_statusitems.c ds_menubar.c ds_rebind.c ds_params.c -lobjc

test_statusitems-host: test_statusitems.c ds_statusitems.c ds_statusitems.h ds_menubar.c ds_menubar.h ds_rebind.c ds_params.c ds_palette.h
	$(HOSTCC) -O2 -Wall -Werror=implicit-function-declaration -Wno-deprecated-declarations $(CF) -o $@ test_statusitems.c ds_statusitems.c ds_menubar.c ds_rebind.c ds_params.c -lobjc

test_dock: test_dock.c ds_dock.c ds_dock.h ds_rebind.c ds_params.c
	$(CC) $(CFLAGS) $(CF) -o $@ test_dock.c ds_dock.c ds_rebind.c ds_params.c -lobjc

test_dock-host: test_dock.c ds_dock.c ds_dock.h ds_rebind.c ds_params.c
	$(HOSTCC) -O2 -Wall -Werror=implicit-function-declaration -Wno-deprecated-declarations $(CF) -o $@ test_dock.c ds_dock.c ds_rebind.c ds_params.c -lobjc

it_dock: it_dock.m
	$(CC) $(CFLAGS) $(COCOA) -o $@ it_dock.m

it_statusitems: it_statusitems.m darkmode.dylib
	$(CC) $(CFLAGS) $(COCOA) -o $@ it_statusitems.m

test_menubar-host: test_menubar.c ds_menubar.c ds_menubar.h ds_statusitems.c ds_statusitems.h ds_rebind.c ds_rebind.h ds_params.c ds_params.h ds_palette.h
	$(HOSTCC) -O2 -Wall -Werror=implicit-function-declaration -Wno-deprecated-declarations $(CF) -o $@ test_menubar.c ds_menubar.c ds_statusitems.c ds_rebind.c ds_params.c -lobjc

it_menubar: it_menubar.m darkmode.dylib
	$(CC) $(CFLAGS) $(COCOA) -o $@ it_menubar.m

it_system: it_system.m it_grab.h darkmode.dylib
	$(CC) $(CFLAGS) $(COCOA) -o $@ it_system.m

it_params: it_params.m ds_params.c ds_params.h
	$(CC) $(CFLAGS) -fno-objc-arc -DDS_PARAMS_TEST=1 -framework Foundation -o $@ it_params.m ds_params.c

# The proof records' tool (proof/CONTRACT.md): MRC, Foundation, 10.9 APIs
proof/records: proof/records.m
	$(CC) $(CFLAGS) -fno-objc-arc -framework Foundation -o $@ proof/records.m

# host only: the newest reference must have been made from this catalogue
gates-check:
	@ref=`ls gates/reference/macos-*.txt 2>/dev/null | sort -V | tail -1`; \
	 [ -n "$$ref" ] || { echo "gates-check: SKIP: no reference in gates/reference/; regenerate: sh gates/reference.sh, on macOS 10.14+ (reference/ARTIFACTS.md)"; exit 0; }; \
	 want=`sh gates/reference.sh --hash`; \
	 have=`sed -n 's/^# gates-sha256 //p' "$$ref"`; \
	 [ "$$want" = "$$have" ] || { echo "gates-check: $$ref is stale (the gate sources changed): run sh gates/reference.sh"; exit 1; }; \
	 echo "GATES-CHECK OK ($$ref)"

# host-only tools (the modern Mac): Apple's clang, whatever CC is
HOSTCC = /usr/bin/clang
gates/analyze: gates/analyze.m
	$(HOSTCC) -O2 -Wall -fno-objc-arc -Wno-deprecated-declarations -framework Cocoa -o $@ gates/analyze.m

proof/records-host: proof/records.m
	$(HOSTCC) -O2 -Wall -fno-objc-arc -framework Foundation -o $@ proof/records.m

# host: the records and the manifest against the newest catalogue reference
records-check: proof/records-host
	@ref=`ls gates/reference/macos-*.txt 2>/dev/null | sort -V | tail -1`; aref=`ls gates/reference/apps-macos-*.txt 2>/dev/null | sort -V | tail -1`; \
	 proof/records-host check proof "$${ref:--}" --expect-apps gates/corpus $${aref:+--apps-reference "$$aref" --apps-bars proof/apps-bars.txt}

gates-host-test: gates/analyze proof/records-host test_menubar-host test_statusitems-host test_dock-host
	@./test_menubar-host | tail -1; ./test_menubar-host >/dev/null
	@./test_statusitems-host | tail -1; ./test_statusitems-host >/dev/null
	@./test_dock-host | tail -1; ./test_dock-host >/dev/null
	@out=`RECORDS=proof/records-host sh proof/test_records.sh`; st=$$?; echo "$$out" | tail -1; [ $$st -eq 0 ] || { echo "$$out"; exit 1; }
	@for t in gates/test_analyze.sh gates/test_ratchet.sh gates/test_corpus.sh gates/test_suite.sh gates/test_switching.sh; do \
	     out=`sh $$t`; st=$$?; echo "$$out" | tail -1; [ $$st -eq 0 ] || { echo "$$out"; exit 1; }; \
	 done

clean:
	rm -f darkmode.dylib sanity_checks it_rebind it_textcolor it_textview it_inspector it_listbg it_syscolor it_textfield it_reference it_covreport covreport darkmode it_earlyload it_iconview it_titlebar it_appviews it_layerbg it_redraw it_switch it_textlayer it_titletext it_buttonimage it_viewtree it_occurrence it_webview gates/vm/viewtree.dylib gates/test_gate it_catalogue gates/analyze proof/records proof/records-host it_params it_system test_menubar test_menubar-host it_menubar it_rebind_multi it_rebind_late.dylib test_statusitems test_statusitems-host it_statusitems test_dock test_dock-host it_dock
	rm -rf DarkMode.bundle
