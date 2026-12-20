cmake_minimum_required(VERSION 3.25)
project(darkmode LANGUAGES C OBJC)

find_package(MavericksShipyard REQUIRED)
include(MavericksCompatGuard)
include(CTest)

# Two builds from one tree. The default (preset x86_64) builds for 10.9: the payload, the
# switch, the bundle and the tests that run on 10.9. DARKMODE_HOST=ON (preset host) builds
# the host's tools with the host's compiler: the analyzer, the records gate and the tests
# that run there.
option(DARKMODE_HOST "build the host's tools, not 10.9's" OFF)

set(S "${CMAKE_SOURCE_DIR}")
set(B "${CMAKE_BINARY_DIR}")

# The tests and scripts run from the build directory as they ran from a built source tree:
# the directories that receive build outputs are real here, and everything else in them is
# a link to the source.
set(DM_OUTPUT_NAMES darkmode.dylib darkmode DarkMode.bundle sanity_checks covreport analyze
    records records-host test_gate viewtree.dylib it_rebind_late.dylib)
function(dm_mirror rel)
  file(MAKE_DIRECTORY "${B}/${rel}")
  file(GLOB _entries CONFIGURE_DEPENDS LIST_DIRECTORIES true RELATIVE "${S}/${rel}" "${S}/${rel}/*")
  foreach(e ${_entries})
    set(_rel "${rel}/${e}")
    string(REGEX REPLACE "^\\./" "" _rel "${_rel}")
    if(e MATCHES "^(\\.git|\\._.*)$" OR e IN_LIST DM_OUTPUT_NAMES OR e MATCHES "^(it|test)_[a-z_]+(-host)?$"
       OR _rel IN_LIST DM_MIRRORED)
      continue()
    endif()
    if(NOT EXISTS "${B}/${_rel}" AND NOT IS_SYMLINK "${B}/${_rel}")
      file(CREATE_LINK "${S}/${_rel}" "${B}/${_rel}" SYMBOLIC)
    endif()
  endforeach()
endfunction()
set(DM_MIRRORED gates gates/vm proof)
foreach(d . ${DM_MIRRORED})
  dm_mirror(${d})
endforeach()

set(DM_WARN -Wall -Werror=implicit-function-declaration -O2)

# dm_exe(<name> <sources>... [OUT <dir>] [FRAMEWORKS ...] [DEFS ...] [FLAGS ...] [LIBS ...] [PAYLOAD])
function(dm_exe name)
  cmake_parse_arguments(A "PAYLOAD;SHARED" "OUT;OUTPUT_NAME" "FRAMEWORKS;DEFS;FLAGS;LIBS" ${ARGN})
  if(A_SHARED)
    add_library(${name} SHARED ${A_UNPARSED_ARGUMENTS})
    set_target_properties(${name} PROPERTIES PREFIX "" SUFFIX "")
  else()
    add_executable(${name} ${A_UNPARSED_ARGUMENTS})
  endif()
  set(_out "${B}")
  if(A_OUT)
    set(_out "${B}/${A_OUT}")
  endif()
  set(_oname ${name})
  if(A_OUTPUT_NAME)
    set(_oname ${A_OUTPUT_NAME})
  endif()
  set_target_properties(${name} PROPERTIES OUTPUT_NAME ${_oname}
    RUNTIME_OUTPUT_DIRECTORY "${_out}" LIBRARY_OUTPUT_DIRECTORY "${_out}")
  target_include_directories(${name} PRIVATE "${S}/src")
  target_compile_options(${name} PRIVATE ${DM_WARN} ${A_FLAGS})
  target_compile_definitions(${name} PRIVATE ${A_DEFS})
  foreach(f ${A_FRAMEWORKS})
    target_link_libraries(${name} PRIVATE "-framework ${f}")
  endforeach()
  target_link_libraries(${name} PRIVATE ${A_LIBS})
  if(A_PAYLOAD)
    add_dependencies(${name} darkmode_payload)
  endif()
endfunction()

if(DARKMODE_HOST)
  dm_exe(analyze gates/analyze.m OUT gates FRAMEWORKS Cocoa FLAGS -fno-objc-arc -Wno-deprecated-declarations)
  dm_exe(appearance_probe_host gates/appearance-probe.m OUT gates OUTPUT_NAME appearance-probe FRAMEWORKS Cocoa FLAGS -fobjc-arc)
  dm_exe(records_host proof/records.c OUT proof OUTPUT_NAME records-host)
  set(_cf CoreFoundation ApplicationServices)
  dm_exe(test_menubar_host tests/unit/test_menubar.c src/ds_menubar.c src/ds_statusitems.c src/ds_rebind.c src/ds_params.c
    OUTPUT_NAME test_menubar-host FRAMEWORKS ${_cf} LIBS objc FLAGS -Wno-deprecated-declarations)
  dm_exe(test_statusitems_host tests/unit/test_statusitems.c src/ds_statusitems.c src/ds_menubar.c src/ds_rebind.c src/ds_params.c
    OUTPUT_NAME test_statusitems-host FRAMEWORKS ${_cf} LIBS objc FLAGS -Wno-deprecated-declarations)
  dm_exe(test_dock_host tests/unit/test_dock.c src/ds_dock.c src/ds_rebind.c src/ds_params.c
    OUTPUT_NAME test_dock-host FRAMEWORKS ${_cf} LIBS objc FLAGS -Wno-deprecated-declarations)
  add_test(NAME menubar-unit COMMAND ./test_menubar-host WORKING_DIRECTORY "${B}")
  add_test(NAME statusitems-unit COMMAND ./test_statusitems-host WORKING_DIRECTORY "${B}")
  add_test(NAME dock-unit COMMAND ./test_dock-host WORKING_DIRECTORY "${B}")
  add_test(NAME records COMMAND sh proof/test_records.sh WORKING_DIRECTORY "${B}")
  add_test(NAME artifacts-absent COMMAND sh gates/test_artifacts_absent.sh WORKING_DIRECTORY "${B}")
  add_test(NAME reference-fresh COMMAND sh gates/check-reference.sh WORKING_DIRECTORY "${B}")
  set_tests_properties(records artifacts-absent PROPERTIES ENVIRONMENT "RECORDS=${B}/proof/records-host")
  foreach(t analyze ratchet corpus suite switching)
    add_test(NAME gates-${t} COMMAND sh gates/test_${t}.sh WORKING_DIRECTORY "${B}")
  endforeach()
  set_property(TEST menubar-unit statusitems-unit dock-unit records artifacts-absent reference-fresh
    gates-analyze gates-ratchet gates-corpus gates-suite gates-switching PROPERTY LABELS host)
  return()
endif()

if(NOT DEFINED DARKMODE_VERSION)
  message(FATAL_ERROR "Set DARKMODE_VERSION to the Shipyard-derived package version (any, such as 0, for a test build)")
endif()

# The Sparkle updater the package installs beside the tree.
include(MavericksSparkle)
mavericks_add_updater_app(
  PRODUCT darkmode
  PRODUCT_NAME "darkmode"
  ICON "${S}/resources/AppIcon.icns"
  VERSION "${DARKMODE_VERSION}"
  CONFIRM_TITLE "darkmode updated"
  CONFIRM_BODY "Apps pick up the new version when they next open.")

set(CF CoreFoundation ApplicationServices)
set(PAYLOAD_SRC src/darkmode_payload.c src/ds_menubar.c src/ds_statusitems.c src/ds_dock.c src/ds_core.c src/ds_rebind.c src/ds_paint.c
    src/ds_textcolor.c src/ds_toggle.c src/ds_listbg.c src/ds_titlebar.c src/ds_coverage.c src/ds_remap.c src/ds_textview.c src/ds_color.c
    src/ds_syscolor.c src/ds_fieldcell.c src/ds_iconview.c src/ds_appviews.c src/ds_scroller.c src/ds_segment.c src/ds_layerbg.c
    src/ds_occurrence.c src/ds_webview.c src/ds_params.c src/ds_role.c src/ds_refresh.c src/ds_prefpane.c src/ds_sysevents.c src/ds_appearance.c)

# The payload MIP loads into each app: pure C, GC-neutral (System Preferences on 10.9 is
# garbage-collected, and an __objc_imageinfo section would mark it otherwise).
dm_exe(darkmode_payload ${PAYLOAD_SRC} SHARED OUTPUT_NAME darkmode.dylib FRAMEWORKS ${CF} LIBS objc FLAGS -fPIC)
set_target_properties(darkmode_payload PROPERTIES INSTALL_NAME_DIR "@rpath")
get_filename_component(_cl_bin "${CMAKE_C_COMPILER}" DIRECTORY)
find_program(DM_OTOOL NAMES llvm-otool otool HINTS "${_cl_bin}" REQUIRED)
add_custom_command(TARGET darkmode_payload POST_BUILD
  COMMAND sh "${S}/build/gc-check.sh" "${DM_OTOOL}" "$<TARGET_FILE:darkmode_payload>" VERBATIM)
# platform: the payload swizzles (method_setImplementation), so the strict Objective-C analyzer cannot
#   measure it (fail-closed, exit 4), and the selector list flags labelColor and secondaryLabelColor, which
#   the payload only names to look up first (class_getClassMethod) or sends to NSRulerView's own 10.9 getter.
#   mavericks_assert_binary_compatible forwards no allowed selectors, so the guard runs here with them, as
#   iTerm2's build/record-build.sh runs it; retired when shipyard's function takes them (shipyard QUEUE).
set(_dm_guard_env "MAVERICKS_DEVIATIONS_ROOT=${S}" "MAVERICKS_ALLOW_ARCHS=${CMAKE_OSX_ARCHITECTURES}"
    "MAVERICKS_ALLOW_SELECTORS=labelColor|secondaryLabelColor")
if(CMAKE_NM)
  list(APPEND _dm_guard_env "NM=${CMAKE_NM}")
endif()
add_custom_command(TARGET darkmode_payload POST_BUILD
  COMMAND ${CMAKE_COMMAND} -E env ${_dm_guard_env}
          sh "${MAVERICKS_SHARED_DIR}/scripts/assert_binary_compatible.sh" "$<TARGET_FILE:darkmode_payload>"
  VERBATIM COMMENT "compat guard: assert darkmode_payload is 10.9-safe")

dm_exe(darkmode_cli src/darkmode.c src/ds_toggle.c FRAMEWORKS ${CF} OUTPUT_NAME darkmode)
dm_exe(notelisten tests/vm/notelisten.c FRAMEWORKS ${CF})
dm_exe(winlum tests/vm/winlum.c FRAMEWORKS ${CF})
dm_exe(click tests/vm/click.c FRAMEWORKS ApplicationServices)
dm_exe(menu_shown tests/vm/menu-shown.c src/ds_toggle.c FRAMEWORKS CoreFoundation OUTPUT_NAME menu-shown)
dm_exe(viewtree_post gates/vm/viewtree-post.c FRAMEWORKS CoreFoundation OUTPUT_NAME viewtree-post)
mavericks_assert_binary_compatible(darkmode_cli)

# Dark Mode.app, the per-user helper that runs Auto (its LaunchAgent: packaging/dev.mavergreen.darkmode.helper.plist).
dm_exe(dark_mode_app helper/main.m helper/DMHelper.m helper/DMScripting.m helper/DMStatusMenu.m helper/DMPlace.m helper/dm_locate.c src/ds_toggle.c src/ds_schedule.c src/ds_sun.c src/ds_zonetab.c
  OUTPUT_NAME "Dark Mode" FRAMEWORKS Cocoa CoreLocation IOKit ${CF} FLAGS -fobjc-arc)
target_include_directories(dark_mode_app PRIVATE "${S}/helper")
set_target_properties(dark_mode_app PROPERTIES MACOSX_BUNDLE TRUE
  MACOSX_BUNDLE_INFO_PLIST "${S}/helper/Info.plist"
  MACOSX_BUNDLE_SHORT_VERSION_STRING "${DARKMODE_VERSION}" MACOSX_BUNDLE_BUNDLE_VERSION "${DARKMODE_VERSION}")
# Its dictionary (Info.plist OSAScriptingDefinition), in the bundle's Resources.
target_sources(dark_mode_app PRIVATE "${S}/helper/DarkMode.sdef")
set_source_files_properties("${S}/helper/DarkMode.sdef" PROPERTIES MACOSX_PACKAGE_LOCATION Resources)
mavericks_assert_binary_compatible(dark_mode_app)
# Its menu-bar item, built in-process from the helper's sources (the vm test helper-menu).
dm_exe(it_helper_menu tests/it/it_helper_menu.m helper/DMStatusMenu.m src/ds_toggle.c FRAMEWORKS Cocoa ${CF} FLAGS -fobjc-arc)
target_include_directories(it_helper_menu PRIVATE "${S}/helper")

dm_exe(records proof/records.c OUT proof)
# The bundle step runs records on the building host, which may be Linux: a build of its own with the
# host's compiler (records is plain C), beside the 10.9 one the tests run. No -Werror: a warning
# only another host's compiler gives must not stop the package (the 10.9 build keeps its warnings).
find_program(DM_HOST_CC NAMES cc gcc clang NO_CMAKE_FIND_ROOT_PATH REQUIRED)
add_custom_command(OUTPUT "${B}/proof/records-host"
  COMMAND "${DM_HOST_CC}" -std=c99 -O2 -o "${B}/proof/records-host" "${S}/proof/records.c"
  DEPENDS "${S}/proof/records.c" VERBATIM COMMENT "records, for this host")
add_custom_target(records_host ALL DEPENDS "${B}/proof/records-host")

file(GLOB DM_RECORDS CONFIGURE_DEPENDS "${S}/proof/apps/*.json")
add_custom_command(OUTPUT "${B}/DarkMode.bundle/Contents/Info.plist"
  COMMAND sh build/bundle.sh "${B}/proof/records-host" darkmode.dylib DarkMode.bundle
  DEPENDS darkmode_payload records_host "${B}/proof/records-host" "${S}/targets.conf" "${S}/mipbundle.sh" "${S}/build/bundle.sh" "${S}/resources/darkmode-systemevents.sdef"
          "${S}/proof/fixes.json" "${S}/proof/apps" ${DM_RECORDS}
  WORKING_DIRECTORY "${B}" VERBATIM)
add_custom_target(DarkMode.bundle ALL DEPENDS "${B}/DarkMode.bundle/Contents/Info.plist")

# The tests that run on 10.9, as make check ran them.
dm_exe(sanity_checks tests/unit/sanity_checks.c src/ds_core.c src/ds_paint.c src/ds_coverage.c src/ds_remap.c src/ds_role.c FRAMEWORKS ${CF} LIBS objc)
dm_exe(it_rebind_multi tests/it/it_rebind_multi.c src/ds_rebind.c)
dm_exe(it_rebind_late tests/it/it_rebind_late.c SHARED OUTPUT_NAME it_rebind_late.dylib)
dm_exe(it_rebind tests/it/it_rebind.m src/ds_rebind.c src/ds_core.c FRAMEWORKS Cocoa ${CF} LIBS -Wl,-undefined,dynamic_lookup)
dm_exe(it_textcolor tests/it/it_textcolor.m src/ds_textcolor.c src/ds_color.c src/ds_paint.c src/ds_coverage.c FRAMEWORKS Cocoa)
dm_exe(it_textview tests/it/it_textview.m src/ds_textview.c src/ds_syscolor.c src/ds_color.c src/ds_remap.c src/ds_paint.c src/ds_coverage.c FRAMEWORKS Cocoa)
dm_exe(it_syscolor tests/it/it_syscolor.m src/ds_syscolor.c src/ds_listbg.c src/ds_color.c src/ds_paint.c src/ds_coverage.c FRAMEWORKS Cocoa)
add_library(viewtree SHARED gates/vm/viewtree.m)
set_target_properties(viewtree PROPERTIES PREFIX "" SUFFIX "" OUTPUT_NAME viewtree.dylib LIBRARY_OUTPUT_DIRECTORY "${B}/gates/vm")
target_compile_options(viewtree PRIVATE -Wall -O2)
target_link_libraries(viewtree PRIVATE "-framework Cocoa" "-framework QuartzCore")
dm_exe(it_viewtree tests/it/it_viewtree.m src/ds_coverage.c FRAMEWORKS Cocoa QuartzCore)
add_dependencies(it_viewtree viewtree)
dm_exe(it_occurrence tests/it/it_occurrence.m src/ds_occurrence.c src/ds_remap.c src/ds_color.c src/ds_paint.c src/ds_coverage.c src/ds_params.c src/ds_rebind.c
  FRAMEWORKS Cocoa QuartzCore DEFS DS_PARAMS_TEST=1)
foreach(t it_textlayer it_titletext it_buttonimage it_statusitems it_menubar it_system)
  dm_exe(${t} tests/it/${t}.m FRAMEWORKS Cocoa PAYLOAD)
endforeach()
foreach(t it_redraw it_switch)
  dm_exe(${t} tests/it/${t}.m FRAMEWORKS Cocoa QuartzCore PAYLOAD)
endforeach()
dm_exe(it_textfield tests/it/it_textfield.m FRAMEWORKS Cocoa FLAGS -fobjc-arc PAYLOAD)
dm_exe(it_earlyload tests/it/it_earlyload.m src/ds_toggle.c FRAMEWORKS Cocoa FLAGS -fobjc-arc PAYLOAD)
dm_exe(it_iconview tests/it/it_iconview.m src/ds_iconview.c src/ds_color.c src/ds_paint.c src/ds_coverage.c FRAMEWORKS Cocoa Quartz)
dm_exe(it_titlebar tests/it/it_titlebar.m src/ds_titlebar.c src/ds_paint.c src/ds_coverage.c FRAMEWORKS Cocoa QuartzCore)
dm_exe(it_webview tests/it/it_webview.m src/ds_webview.c src/ds_remap.c src/ds_color.c src/ds_paint.c src/ds_coverage.c src/ds_params.c FRAMEWORKS Cocoa WebKit)
dm_exe(it_layerbg tests/it/it_layerbg.m src/ds_layerbg.c src/ds_remap.c src/ds_color.c src/ds_paint.c src/ds_coverage.c src/ds_params.c src/ds_role.c
  FRAMEWORKS Cocoa QuartzCore)
dm_exe(it_appviews tests/it/it_appviews.m src/ds_appviews.c src/ds_layerbg.c src/ds_occurrence.c src/ds_rebind.c src/ds_fieldcell.c src/ds_syscolor.c
  src/ds_color.c src/ds_remap.c src/ds_paint.c src/ds_coverage.c src/ds_params.c src/ds_role.c FRAMEWORKS Cocoa QuartzCore)
dm_exe(it_catalogue tests/it/it_catalogue.m gates/gate.m gates/harness.m gates/catalogue.m gates/pinned.m
  FRAMEWORKS Cocoa FLAGS -fno-objc-arc PAYLOAD)
target_include_directories(it_catalogue PRIVATE "${S}/gates")
dm_exe(test_gate gates/test_gate.m gates/gate.m OUT gates FRAMEWORKS Cocoa FLAGS -fno-objc-arc)
dm_exe(appearance_probe gates/appearance-probe.m OUT gates OUTPUT_NAME appearance-probe FRAMEWORKS Cocoa FLAGS -fobjc-arc)
target_include_directories(test_gate PRIVATE "${S}/gates")
dm_exe(it_inspector tests/it/it_inspector.m src/ds_textview.c src/ds_syscolor.c src/ds_textcolor.c src/ds_listbg.c src/ds_color.c src/ds_remap.c
  src/ds_paint.c src/ds_coverage.c FRAMEWORKS Cocoa)
dm_exe(it_appearance tests/it/it_appearance.m src/ds_appearance.c src/ds_params.c FRAMEWORKS Cocoa WebKit)
dm_exe(it_listbg tests/it/it_listbg.m src/ds_listbg.c src/ds_color.c src/ds_remap.c src/ds_paint.c src/ds_coverage.c FRAMEWORKS Cocoa)
dm_exe(it_reference tests/it/it_reference.c src/ds_reference.c)
dm_exe(it_covreport tests/it/it_covreport.c reference/report/covreport.c src/ds_reference.c DEFS COVREPORT_NO_MAIN)
target_include_directories(it_covreport PRIVATE "${S}/reference/report")
dm_exe(covreport reference/report/covreport.c src/ds_reference.c)
dm_exe(schedule_test tests/schedule-test.c src/ds_sun.c src/ds_schedule.c src/ds_zonetab.c OUTPUT_NAME schedule-test)
dm_exe(locate_test tests/locate-test.c helper/dm_locate.c OUTPUT_NAME locate-test)
dm_exe(test_menubar tests/unit/test_menubar.c src/ds_menubar.c src/ds_statusitems.c src/ds_rebind.c src/ds_params.c FRAMEWORKS ${CF} LIBS objc)
dm_exe(test_statusitems tests/unit/test_statusitems.c src/ds_statusitems.c src/ds_menubar.c src/ds_rebind.c src/ds_params.c FRAMEWORKS ${CF} LIBS objc)
dm_exe(test_dock tests/unit/test_dock.c src/ds_dock.c src/ds_rebind.c src/ds_params.c FRAMEWORKS ${CF} LIBS objc)
dm_exe(it_dock tests/it/it_dock.m FRAMEWORKS Cocoa)
dm_exe(it_params tests/it/it_params.m src/ds_params.c src/ds_appearance.c FRAMEWORKS Cocoa FLAGS -fno-objc-arc DEFS DS_PARAMS_TEST=1)

# dm_test(<name> <shell command>): run from the build directory, in make check's order.
function(dm_test name)
  add_test(NAME ${name} COMMAND sh -c "${ARGN}" WORKING_DIRECTORY "${B}")
  set_tests_properties(${name} PROPERTIES LABELS vm RUN_SERIAL TRUE)
endfunction()
dm_test(sanity "./sanity_checks")
dm_test(gate [=[out=`gates/test_gate 2>&1`; st=$?; echo "$out" | tail -1; [ $st -eq 0 ] || { echo "$out" | grep -v '^ok'; exit 1; }]=])
dm_test(rebind [=[base=`./it_rebind`; hooked=`./it_rebind hook`; echo "rebind baseline=$base hooked=$hooked"; [ "$hooked" -lt `expr $base - 50` ]]=])
foreach(s textcolor textview inspector listbg syscolor textfield earlyload)
  dm_test(${s} "sh gates/suite.sh ./it_${s}")
endforeach()
dm_test(earlyload-before-nsapp "sh gates/suite.sh ./it_earlyload ./darkmode.dylib before-nsapp")
foreach(s iconview titlebar appviews layerbg redraw switch textlayer titletext buttonimage viewtree occurrence
          webview params system rebind_multi)
  dm_test(${s} "sh gates/suite.sh ./it_${s}")
endforeach()
foreach(s menubar statusitems)
  dm_test(${s}-unit "sh gates/suite.sh ./test_${s}")
endforeach()
dm_test(it-statusitems "sh gates/suite.sh ./it_statusitems")
dm_test(dock-unit "sh gates/suite.sh ./test_dock")
dm_test(it-menubar "sh gates/suite.sh ./it_menubar")
dm_test(catalogue [=[out=`./it_catalogue 2>&1`; st=$?; echo "$out" | tail -1; [ $st -eq 0 ] || { echo "$out" | grep -v '^ok'; exit 1; }]=])
dm_test(mipbundle "sh gates/suite.sh sh tests/it/it_mipbundle.sh")
dm_test(appearance "sh gates/suite.sh ./it_appearance")
dm_test(reference "./it_reference")
dm_test(records-test "sh gates/suite.sh sh proof/test_records.sh")
dm_test(artifacts-absent "sh gates/suite.sh sh gates/test_artifacts_absent.sh")
dm_test(records "sh proof/check-records.sh proof/records")
dm_test(covreport "./it_covreport")
dm_test(schedule "./schedule-test")
dm_test(locate "./locate-test")
dm_test(toggle "sh ${S}/tests/vm/toggle-test.sh ${B}")
dm_test(helper "sh ${S}/tests/vm/helper-test.sh ${B}")
dm_test(applescript "sh ${S}/tests/vm/applescript-test.sh ${B} helper")
dm_test(applescript-sysevents "sh ${S}/tests/vm/applescript-test.sh ${B} sysevents")
set_tests_properties(applescript-sysevents PROPERTIES SKIP_RETURN_CODE 77)   # no MIP, or System Events already running
dm_test(helper-menu "sh gates/suite.sh ./it_helper_menu ./darkmode")
dm_test(prefpane "sh ${S}/tests/vm/prefpane-test.sh ${B}")
set_tests_properties(prefpane PROPERTIES SKIP_RETURN_CODE 77)   # no MIP, or System Preferences already open

# Tests that need no Aqua session, only the 10.9 binaries (label host is the host preset's: the modern Mac).
set_property(TEST sanity rebind_multi menubar-unit statusitems-unit dock-unit reference records-test artifacts-absent
  records covreport schedule locate PROPERTY LABELS vm-noaqua)
