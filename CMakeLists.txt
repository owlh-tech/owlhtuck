cmake_minimum_required(VERSION 3.21)
project(pocket VERSION 0.1 LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_AUTOMOC ON)

find_package(Qt6 6.5 REQUIRED COMPONENTS Core Gui Widgets Network Concurrent Qml Quick Test)
qt_standard_project_setup(REQUIRES 6.5)
qt_policy(SET QTP0004 NEW)

# The core: no Qt Quick, no UI. Unit tested on its own.
add_library(pocket-core STATIC
    src/core/Item.h
    src/core/Hotkey.h src/core/Hotkey.cpp
    src/core/Settings.h src/core/Settings.cpp
    src/core/Actions.h src/core/Actions.cpp
)
target_include_directories(pocket-core PUBLIC src)
target_link_libraries(pocket-core PUBLIC Qt6::Core Qt6::Network)

# Each area adds its files in its own block below, so work on different
# areas merges without touching the same lines.

# core: matching, ranking, history, pins
target_sources(pocket-core PRIVATE
    src/core/Matcher.h src/core/Matcher.cpp
    src/core/History.h src/core/History.cpp
    src/core/Pins.h src/core/Pins.cpp
    src/core/Ranker.h src/core/Ranker.cpp
)

# core: calculator, units, currency
target_sources(pocket-core PRIVATE
    src/core/Calc.h src/core/Calc.cpp
    src/core/Units.h src/core/Units.cpp
    src/core/Currency.h src/core/Currency.cpp
    src/core/RatesFeed.h src/core/RatesFeed.cpp
)

# core: paths and file peeks
target_sources(pocket-core PRIVATE
    src/core/Paths.h src/core/Paths.cpp
    src/core/FilePeek.h src/core/FilePeek.cpp
)
# FilePeek reads image sizes with QImageReader (QtGui, no QGuiApplication needed).
target_link_libraries(pocket-core PUBLIC Qt6::Gui)

# core: web addresses and favicons
# (the url area adds Url.* and Favicons.* here)

# core: emoji
# (the emoji area adds Emoji.* and the emoji.json resource here)

# The library a host links: the window, the Win32 wrappers and the QML
# module `Pocket`. It knows nothing about wintuck.
qt_add_library(pocket STATIC
    src/win/Surface.h src/win/Surface.cpp
    src/win/Desktop.h src/win/Desktop.cpp
    src/win/HotkeyWin.h src/win/HotkeyWin.cpp
    src/win/Autostart.h src/win/Autostart.cpp
    src/ui/Pocket.h src/ui/Pocket.cpp
    src/ui/ItemModel.h src/ui/ItemModel.cpp
    src/win/Instance.h src/win/Instance.cpp
)

# win: apps (shell:AppsFolder, icons, launching)
target_sources(pocket PRIVATE
    src/win/Apps.h src/win/Apps.cpp
    src/win/AppIcons.h src/win/AppIcons.cpp
    src/win/Launcher.h src/win/Launcher.cpp
)
target_link_libraries(pocket PUBLIC ole32 propsys)

# win: recent files
target_sources(pocket PRIVATE
    src/win/RecentFiles.h src/win/RecentFiles.cpp
)
target_link_libraries(pocket PUBLIC ole32)

# win: system (profile card, stats, windows, settings pages, power)
target_sources(pocket PRIVATE
    src/win/SystemInfo.h src/win/SystemInfo.cpp
    src/win/Windows.h src/win/Windows.cpp
    src/win/Power.h src/win/Power.cpp
    src/win/SettingsPages.h src/win/SettingsPages.cpp
)
qt_add_resources(pocket "settings_pages" PREFIX "/pocket" BASE src/win FILES src/win/settings-pages.json)
target_link_libraries(pocket PUBLIC wlanapi iphlpapi secur32 netapi32 powrprof version ole32 propsys)

# win: preview (thumbnails, DWM thumbnails, preview handlers)
set(POCKET_PREVIEW_SOURCES
    src/win/Thumbs.h src/win/Thumbs.cpp
    src/win/DwmThumb.h src/win/DwmThumb.cpp
    src/win/PreviewHost.h src/win/PreviewHost.cpp
)
target_sources(pocket PRIVATE ${POCKET_PREVIEW_SOURCES})
target_link_libraries(pocket PUBLIC gdi32 ole32 shlwapi uuid)

# win: clipboard history
# C++/WinRT (from the Windows SDK) for Windows.ApplicationModel.DataTransfer;
# windowsapp is its umbrella import library.
target_sources(pocket PRIVATE
    src/win/ClipboardHistory.h src/win/ClipboardHistory.cpp
)
target_link_libraries(pocket PUBLIC windowsapp)

set_source_files_properties(qml/Theme.qml qml/Pointer.qml PROPERTIES QT_QML_SINGLETON_TYPE TRUE)

qt_add_qml_module(pocket
    URI Pocket
    VERSION 1.0
    QML_FILES
        qml/Theme.qml
        qml/Pointer.qml
        qml/PocketWindow.qml
        qml/KeyCap.qml
        qml/ItemIcon.qml
        qml/Selection.qml
        qml/ResultsView.qml
        qml/PreviewPane.qml
        qml/ActionsList.qml
        qml/StartPage.qml
        qml/ProfileCard.qml
        qml/AllApps.qml
)

# pocket.lib would clash with pocket.exe's import library.
set_target_properties(pocket PROPERTIES OUTPUT_NAME pocket-lib)
target_include_directories(pocket PUBLIC src)
target_compile_definitions(pocket PUBLIC UNICODE _UNICODE NOMINMAX WIN32_LEAN_AND_MEAN)
target_link_libraries(pocket PUBLIC
    pocket-core Qt6::Core Qt6::Gui Qt6::Concurrent Qt6::Qml Qt6::Quick
    user32 shell32 dwmapi advapi32 shcore)
# Pocket.cpp imports the static QML plugin, so whoever links `pocket` (the app,
# or a host such as wintuck) gets the plugin with it.
target_link_libraries(pocket INTERFACE pocketplugin)

# Everything below is for Pocket's own build only. A host that adds Pocket
# with add_subdirectory (wintuck) gets the library and nothing else.
if(PROJECT_IS_TOP_LEVEL)

# The standalone app: pocket.exe.
qt_add_executable(pocket-app WIN32
    src/app/main.cpp
    src/app/pocket.manifest
)
set_target_properties(pocket-app PROPERTIES OUTPUT_NAME pocket)
target_link_libraries(pocket-app PRIVATE pocket Qt6::Widgets)

# Unit tests for the core.
enable_testing()
qt_add_executable(pocket-tests tests/tst_core.cpp)
target_link_libraries(pocket-tests PRIVATE pocket-core Qt6::Test)
add_test(NAME core COMMAND pocket-tests)

# Further test executables, one per area, go below in their own blocks.

# tests: ranking
qt_add_executable(pocket-ranking-tests tests/tst_ranking.cpp)
target_link_libraries(pocket-ranking-tests PRIVATE pocket-core Qt6::Test)
add_test(NAME ranking COMMAND pocket-ranking-tests)

# tests: calc
qt_add_executable(pocket-calc-tests tests/tst_calc.cpp)
target_link_libraries(pocket-calc-tests PRIVATE pocket-core Qt6::Test)
add_test(NAME calc COMMAND pocket-calc-tests)

# tests: paths
# RecentFiles.cpp is compiled in directly rather than linking `pocket`, which
# would drag in Qt Quick and the QML plugin.
qt_add_executable(pocket-paths-tests tests/tst_paths.cpp src/win/RecentFiles.h src/win/RecentFiles.cpp)
target_compile_definitions(pocket-paths-tests PRIVATE UNICODE _UNICODE NOMINMAX WIN32_LEAN_AND_MEAN)
target_link_libraries(pocket-paths-tests PRIVATE pocket-core Qt6::Gui Qt6::Test shell32 ole32)
add_test(NAME paths COMMAND pocket-paths-tests)

# tests: apps
# Compiles the area's sources directly rather than linking all of `pocket`.
qt_add_executable(pocket-tests-apps
    tests/tst_apps.cpp
    src/win/Apps.h src/win/Apps.cpp
    src/win/AppIcons.h src/win/AppIcons.cpp
    src/win/Launcher.h src/win/Launcher.cpp
)
target_include_directories(pocket-tests-apps PRIVATE src)
target_compile_definitions(pocket-tests-apps PRIVATE UNICODE _UNICODE NOMINMAX WIN32_LEAN_AND_MEAN)
target_link_libraries(pocket-tests-apps PRIVATE
    Qt6::Core Qt6::Gui Qt6::Qml Qt6::Quick Qt6::Test
    user32 shell32 ole32 propsys advapi32)
add_test(NAME apps COMMAND pocket-tests-apps)

# tests: system
# Compiles the system area's sources itself rather than linking all of
# `pocket`, so it builds and runs without the QML module.
qt_add_executable(pocket-tests-system
    tests/tst_system.cpp
    src/win/SystemInfo.cpp src/win/Windows.cpp src/win/Power.cpp src/win/SettingsPages.cpp
    src/win/Desktop.cpp
)
qt_add_resources(pocket-tests-system "settings_pages_test" PREFIX "/pocket" BASE src/win FILES src/win/settings-pages.json)
target_include_directories(pocket-tests-system PRIVATE src)
target_compile_definitions(pocket-tests-system PRIVATE UNICODE _UNICODE NOMINMAX WIN32_LEAN_AND_MEAN)
target_link_libraries(pocket-tests-system PRIVATE Qt6::Core Qt6::Gui Qt6::Quick Qt6::Test
    user32 shell32 dwmapi advapi32 shcore wlanapi iphlpapi secur32 netapi32 powrprof version ole32 propsys)
add_test(NAME system COMMAND pocket-tests-system)

# tests: preview
# The test and the spike compile the preview sources directly instead of
# linking all of `pocket`.
qt_add_executable(pocket-tst-preview tests/tst_preview.cpp ${POCKET_PREVIEW_SOURCES})
target_include_directories(pocket-tst-preview PRIVATE src)
target_compile_definitions(pocket-tst-preview PRIVATE UNICODE _UNICODE NOMINMAX WIN32_LEAN_AND_MEAN)
target_link_libraries(pocket-tst-preview PRIVATE Qt6::Gui Qt6::Quick Qt6::Test
    user32 gdi32 dwmapi ole32 shell32 shlwapi uuid)
add_test(NAME preview COMMAND pocket-tst-preview)

# A manual tool, not a test: a window set up like Pocket's (physical
# pixels, software renderer, transparent layered) with a DWM thumbnail and a
# preview handler over it, to look at. See tools/preview-spike/main.cpp.
qt_add_executable(preview-spike tools/preview-spike/main.cpp ${POCKET_PREVIEW_SOURCES})
target_include_directories(preview-spike PRIVATE src)
target_compile_definitions(preview-spike PRIVATE UNICODE _UNICODE NOMINMAX WIN32_LEAN_AND_MEAN)
target_link_libraries(preview-spike PRIVATE Qt6::Gui Qt6::Qml Qt6::Quick d3d11 dxgi
    user32 gdi32 dwmapi ole32 shell32 shlwapi uuid)

# tests: url
# (the url area adds tests/tst_url.cpp here)

# tests: emoji
# (the emoji area adds tests/tst_emoji.cpp here)

# tests: clipboard
# Compiles ClipboardHistory.cpp directly rather than linking all of `pocket`.
# It only reads the history: the test never writes the user's clipboard.
qt_add_executable(pocket-clipboard-tests
    tests/tst_clipboard.cpp
    src/win/ClipboardHistory.h src/win/ClipboardHistory.cpp
)
target_include_directories(pocket-clipboard-tests PRIVATE src)
target_compile_definitions(pocket-clipboard-tests PRIVATE UNICODE _UNICODE NOMINMAX WIN32_LEAN_AND_MEAN)
target_link_libraries(pocket-clipboard-tests PRIVATE Qt6::Core Qt6::Gui Qt6::Test windowsapp)
add_test(NAME clipboard COMMAND pocket-clipboard-tests)

endif() # PROJECT_IS_TOP_LEVEL

if(PROJECT_IS_TOP_LEVEL)
# tests: start page keys (the real QML module, with a stand-in for Pocket)
qt_add_executable(pocket-startpage-tests tests/tst_startpage.cpp)
target_link_libraries(pocket-startpage-tests PRIVATE pocket Qt6::Test Qt6::Quick)
add_test(NAME startpage COMMAND pocket-startpage-tests)
endif()
