cmake_minimum_required(VERSION 3.21)
# The one version of tuck-win (#5): into Version.h for the exe, its file
# properties and the About card; package.cmd reads it from this line. A
# suffix (-beta) marks work towards that version: it counts as older than
# the release itself, so the update check offers 0.2.0 to a 0.2.0-beta.
set(TUCK_VERSION "0.2.0-beta")
string(REGEX MATCH "^[0-9]+\\.[0-9]+\\.[0-9]+" TUCK_VERSION_NUMBER "${TUCK_VERSION}")
project(tuck-win VERSION ${TUCK_VERSION_NUMBER} LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_AUTOMOC ON)

find_package(Qt6 6.5 REQUIRED COMPONENTS Core Gui Widgets Network Qml Quick)
qt_standard_project_setup(REQUIRES 6.5)
qt_policy(SET QTP0004 NEW)

# Pocket (in pocket/): under add_subdirectory it builds its library
# only, with its QML module `Pocket`. Linking `pocket` brings the module's
# static plugin along. See src/PocketHosting.h.
add_subdirectory(pocket)

qt_add_executable(tuck-win WIN32
    src/main.cpp
    src/Backend.h src/Backend.cpp
    src/Hooks.h src/Hooks.cpp
    src/StallWatch.h src/StallWatch.cpp
    src/SideThread.h src/SideThread.cpp
    src/ParkedFrames.h src/ParkedProbe.h src/ParkedProbe.cpp
    src/Touchpad.h src/Touchpad.cpp
    src/SwipeRecognizer.h src/SwipeRecognizer.cpp
    src/ShakeDetector.h src/ShakeDetector.cpp
    src/Windows.h src/Windows.cpp
    src/AppBar.h src/AppBar.cpp
    src/Motion.h src/Motion.cpp
    src/ClipHosts.h src/Clips.h src/Clips.cpp
    src/Store.h src/Store.cpp
    src/Surface.h src/Surface.cpp
    src/Status.h src/Status.cpp
    src/Radios.h src/Radios.cpp
    src/Brightness.h src/Brightness.cpp
    src/AppIcons.h src/AppIcons.cpp
    src/Tray.h src/Tray.cpp
    src/PocketHosting.h src/PocketHosting.cpp
    src/Autostart.h src/Autostart.cpp
    src/Mica.h src/Mica.cpp
    src/BrandColor.h src/BrandColor.cpp
    src/StashBorders.h src/StashBorders.cpp
    src/BadgeText.h src/TaskbarBadges.h src/TaskbarBadges.cpp
    src/UpdateCheck.h src/Updates.h src/Updates.cpp
    src/Translations.h src/Translations.cpp
    src/tuck-win.manifest
    src/tuck-win.rc
)

configure_file(src/Version.h.in "${CMAKE_CURRENT_BINARY_DIR}/Version.h" @ONLY)
target_include_directories(tuck-win PRIVATE "${CMAKE_CURRENT_BINARY_DIR}")

# Ninja doesn't see the .rc's includes, so a new owlhtuck.ico left the old
# one in the exe (0.1.4 shipped with it). Name the dependencies.
set_source_files_properties(src/tuck-win.rc PROPERTIES
    OBJECT_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/assets/owlhtuck.ico;${CMAKE_CURRENT_BINARY_DIR}/Version.h")
set_source_files_properties(qml/Theme.qml PROPERTIES QT_QML_SINGLETON_TYPE TRUE)

qt_add_qml_module(tuck-win
    URI TuckWin
    VERSION 1.0
    QML_FILES
        qml/Main.qml
        qml/StashService.qml
        qml/StashModel.qml
        qml/StateFile.qml
        qml/Theme.qml
        qml/Palette.qml
        qml/Backdrop.qml
        qml/Ghost.qml
        qml/StashPreview.qml
        qml/Rail.qml
        qml/WindowList.qml
        qml/Calendar.qml
        qml/StatusPanel.qml
        qml/TrayPanel.qml
        qml/SettingsWindow.qml
        qml/SettingsPage.qml
        qml/SettingsCard.qml
        qml/SettingsExpander.qml
        qml/SettingsHeader.qml
        qml/SettingsNote.qml
        qml/SettingsNav.qml
        qml/SettingsGeneral.qml
        qml/SettingsGutters.qml
        qml/SettingsStashes.qml
        qml/SettingsMonitors.qml
        qml/SettingsApps.qml
        qml/SettingsRail.qml
        qml/SettingsKeyboard.qml
        qml/KeyCaps.qml
        qml/ShortcutRecorder.qml
        qml/MonitorPicker.qml
        qml/FluentToggle.qml
        qml/FluentSlider.qml
        qml/FluentComboBox.qml
        qml/FluentButton.qml
        qml/FluentMenu.qml
        qml/FluentScrollBar.qml
        qml/FocusRing.qml
        qml/Tag.qml
        qml/StashGeometry.js
        qml/Poses.js
        qml/Settings.js
)

# The tray owl, white on transparent; recoloured at run time (Backend.cpp).
qt_add_resources(tuck-win "assets"
    PREFIX "/"
    FILES assets/tray-owl.png
)

# The translations (#9): the JSON files in i18n/ at the top of the
# repository, shared with the Mac app (i18n/README.md), compiled in as
# :/i18n/<code>.json. A new language is a new file there plus its line in
# languages.json; the glob picks it up at the next configure.
file(GLOB TUCK_I18N CONFIGURE_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/../i18n/*.json")
qt_add_resources(tuck-win "i18n"
    PREFIX "/i18n"
    BASE "${CMAKE_CURRENT_SOURCE_DIR}/../i18n"
    FILES ${TUCK_I18N}
)

target_compile_definitions(tuck-win PRIVATE UNICODE _UNICODE NOMINMAX WIN32_LEAN_AND_MEAN)
target_link_libraries(tuck-win PRIVATE
    Qt6::Core Qt6::Gui Qt6::Widgets Qt6::Network Qt6::Qml Qt6::Quick pocket
    user32 shell32 dwmapi advapi32 shcore version uuid ole32 oleaut32 wlanapi wbemuuid powrprof windowsapp hid uiautomationcore)

# The input rules: SwipeRecognizer (tests/tst_swipe.cpp) and ShakeDetector
# (tests/tst_shake.cpp); `build.cmd test` runs them.
find_package(Qt6 REQUIRED COMPONENTS Test)
qt_add_executable(swipe-tests tests/tst_swipe.cpp src/SwipeRecognizer.h src/SwipeRecognizer.cpp)
target_link_libraries(swipe-tests PRIVATE Qt6::Core Qt6::Test)
qt_add_executable(shake-tests tests/tst_shake.cpp src/ShakeDetector.h src/ShakeDetector.cpp)
target_link_libraries(shake-tests PRIVATE Qt6::Core Qt6::Test)
# When a packaged app's frame counts as parked (tests/tst_parked.cpp).
qt_add_executable(parked-tests tests/tst_parked.cpp src/ParkedFrames.h)
target_link_libraries(parked-tests PRIVATE Qt6::Core Qt6::Test)
# The thread slow calls to Explorer and the shell run on (tests/tst_side.cpp).
qt_add_executable(side-tests tests/tst_side.cpp src/SideThread.h src/SideThread.cpp)
target_compile_definitions(side-tests PRIVATE UNICODE _UNICODE NOMINMAX WIN32_LEAN_AND_MEAN)
target_link_libraries(side-tests PRIVATE Qt6::Core Qt6::Test user32 ole32)
# How the taskbar's buttons are read for unread badges (tests/tst_badges.cpp).
qt_add_executable(badges-tests tests/tst_badges.cpp src/BadgeText.h)
target_link_libraries(badges-tests PRIVATE Qt6::Core Qt6::Test)
# Which release the update check offers (tests/tst_updates.cpp).
qt_add_executable(updates-tests tests/tst_updates.cpp src/UpdateCheck.h)
target_link_libraries(updates-tests PRIVATE Qt6::Core Qt6::Test)
# The language files as tuck-win reads them (tests/tst_i18n.cpp).
qt_add_executable(i18n-tests tests/tst_i18n.cpp src/Translations.h src/Translations.cpp)
qt_add_resources(i18n-tests "i18n_tests"
    PREFIX "/i18n"
    BASE "${CMAKE_CURRENT_SOURCE_DIR}/../i18n"
    FILES ${TUCK_I18N}
)
target_link_libraries(i18n-tests PRIVATE Qt6::Core Qt6::Qml Qt6::Test)

# Border spike: the colour each open app's stash border would get, from its
# icon. Read only; see tools/border-color-spike/main.cpp.
qt_add_executable(border-color-spike tools/border-color-spike/main.cpp
    src/BrandColor.h src/BrandColor.cpp
    src/AppIcons.h src/AppIcons.cpp
    src/SideThread.h src/SideThread.cpp
    src/Windows.h src/Windows.cpp)
target_compile_definitions(border-color-spike PRIVATE UNICODE _UNICODE NOMINMAX WIN32_LEAN_AND_MEAN)
target_link_libraries(border-color-spike PRIVATE Qt6::Gui Qt6::Quick
    user32 shell32 dwmapi shcore ole32 oleaut32 uuid version windowsapp)
