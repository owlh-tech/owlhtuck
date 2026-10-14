cmake_minimum_required(VERSION 3.21)
project(pocket VERSION 0.1 LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_AUTOMOC ON)

find_package(Qt6 6.5 REQUIRED COMPONENTS Core Gui Widgets Network Qml Quick Test)
qt_standard_project_setup(REQUIRES 6.5)
qt_policy(SET QTP0004 NEW)

# The core: no Qt Quick, no UI. Unit tested on its own.
add_library(pocket-core STATIC
    src/core/Item.h
    src/core/Hotkey.h src/core/Hotkey.cpp
    src/core/Settings.h src/core/Settings.cpp
)
target_include_directories(pocket-core PUBLIC src)
target_link_libraries(pocket-core PUBLIC Qt6::Core Qt6::Network)

# Each area adds its files in its own block below, so work on different
# areas merges without touching the same lines.

# core: matching, ranking, history, pins
target_sources(pocket-core PRIVATE
)

# core: calculator, units, currency
target_sources(pocket-core PRIVATE
)

# core: paths and file peeks
target_sources(pocket-core PRIVATE
)

# The library a host links: the window, the Win32 wrappers and the QML
# module `Pocket`. It knows nothing about wintuck.
qt_add_library(pocket STATIC
    src/win/Surface.h src/win/Surface.cpp
    src/win/Desktop.h src/win/Desktop.cpp
    src/win/HotkeyWin.h src/win/HotkeyWin.cpp
    src/win/Autostart.h src/win/Autostart.cpp
    src/ui/Pocket.h src/ui/Pocket.cpp
)

# win: apps (shell:AppsFolder, icons, launching)
target_sources(pocket PRIVATE
)

# win: recent files
target_sources(pocket PRIVATE
)

# win: system (profile card, stats, windows, settings pages, power)
target_sources(pocket PRIVATE
)

# win: preview (thumbnails, DWM thumbnails, preview handlers)
set(POCKET_PREVIEW_SOURCES
    src/win/Thumbs.h src/win/Thumbs.cpp
    src/win/DwmThumb.h src/win/DwmThumb.cpp
    src/win/PreviewHost.h src/win/PreviewHost.cpp
)
target_sources(pocket PRIVATE ${POCKET_PREVIEW_SOURCES})
target_link_libraries(pocket PUBLIC gdi32 ole32 shlwapi uuid)

set_source_files_properties(qml/Theme.qml PROPERTIES QT_QML_SINGLETON_TYPE TRUE)

qt_add_qml_module(pocket
    URI Pocket
    VERSION 1.0
    QML_FILES
        qml/Theme.qml
        qml/PocketWindow.qml
        qml/KeyCap.qml
)

# pocket.lib would clash with pocket.exe's import library.
set_target_properties(pocket PROPERTIES OUTPUT_NAME pocket-lib)
target_include_directories(pocket PUBLIC src)
target_compile_definitions(pocket PUBLIC UNICODE _UNICODE NOMINMAX WIN32_LEAN_AND_MEAN)
target_link_libraries(pocket PUBLIC
    pocket-core Qt6::Core Qt6::Gui Qt6::Qml Qt6::Quick
    user32 shell32 dwmapi advapi32 shcore)
# Pocket.cpp imports the static QML plugin, so whoever links `pocket` (the app,
# or a host such as wintuck) gets the plugin with it.
target_link_libraries(pocket INTERFACE pocketplugin)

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

# tests: calc

# tests: paths

# tests: apps

# tests: system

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
