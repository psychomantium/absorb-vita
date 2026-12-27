# Modified copy of flutter-vita's audioplayers_vita plugin.cmake for Absorb Vita.
# Upstream: https://github.com/flutter-vita/flutter-vita (zlib License; see LICENSE).
list(APPEND PLUGIN_SOURCES ${CMAKE_CURRENT_LIST_DIR}/audioplayers.c)
list(APPEND PLUGIN_LIBS SceAudio_stub SceAudiodec_stub SceAvPlayer_stub SceSysmodule_stub SceAppMgr_stub)
