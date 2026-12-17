# Invoked by the desktop CMake build after Flutter has resolved dependencies.
function(bundle_android_tools PLATFORM)
  include("${CMAKE_CURRENT_SOURCE_DIR}/flutter/ephemeral/generated_config.cmake")
  if(DEFINED FLUTTER_TARGET_PLATFORM AND NOT "${FLUTTER_TARGET_PLATFORM}" STREQUAL "${PLATFORM}")
    message(FATAL_ERROR "Android Monitor currently supports ${PLATFORM}, not ${FLUTTER_TARGET_PLATFORM}")
  endif()
  set(TOOLS_ROOT "${CMAKE_CURRENT_SOURCE_DIR}/..")
  set(TOOLS_OUTPUT "${CMAKE_CURRENT_BINARY_DIR}/android-tools")
  if(WIN32)
    set(DART_EXECUTABLE "${FLUTTER_ROOT}/bin/cache/dart-sdk/bin/dart.exe")
  else()
    set(DART_EXECUTABLE "${FLUTTER_ROOT}/bin/cache/dart-sdk/bin/dart")
  endif()
  add_custom_target(bundle_android_tools ALL
    COMMAND "${DART_EXECUTABLE}" "${TOOLS_ROOT}/tool/bundle_tools.dart" "${PLATFORM}" "${TOOLS_OUTPUT}"
    WORKING_DIRECTORY "${TOOLS_ROOT}"
    VERBATIM)
  add_dependencies(${BINARY_NAME} bundle_android_tools)
  install(CODE "file(REMOVE_RECURSE \"${CMAKE_INSTALL_PREFIX}/android-tools\")" COMPONENT Runtime)
  install(DIRECTORY "${TOOLS_OUTPUT}/"
    DESTINATION "${CMAKE_INSTALL_PREFIX}/android-tools"
    USE_SOURCE_PERMISSIONS COMPONENT Runtime)
endfunction()
