# Toolchain file for cross-compiling the native core for Windows ARM64 from an x64 host.
#
# The VS "ARM64" toolset ships as bin/Hostx64/arm64 (cross compilers) plus lib/arm64
# (target libraries) and is selected with vcvarsall.bat "x64_arm64". When the VS
# installer is unavailable, the same files can be placed by hand; this file then
# points CMake at them directly.
#
# Usage:  cmake --preset win-arm64-ninja -DCMAKE_TOOLCHAIN_FILE=...
#          (tools/build.ps1 -Arch arm64 does this for you)

if(DEFINED ENV{ATRIUM_ARM64_VS_ROOT} AND NOT ATRIUM_ARM64_VS_ROOT)
    set(ATRIUM_ARM64_VS_ROOT "$ENV{VSINSTALLDIR}")
endif()

# Locate the MSVC toolset that carries the ARM64 target libraries.
# _arm64_msvc_dirs holds <vs>/VC/Tools/MSVC/<version>; the VS root is three levels up.
file(GLOB _arm64_msvc_dirs "$ENV{ProgramFiles}/Microsoft Visual Studio/2022/*/VC/Tools/MSVC/*")
foreach(_d IN LISTS _arm64_msvc_dirs)
    if(EXISTS "${_d}/bin/Hostx64/arm64/cl.exe")
        set(ATRIUM_ARM64_MSVC "${_d}" CACHE PATH "MSVC toolset with the ARM64 target libraries")
        get_filename_component(_vc_dir "${_d}" DIRECTORY)      # <vs>/VC/Tools/MSVC
        get_filename_component(_tools_dir "${_vc_dir}" DIRECTORY)  # <vs>/VC/Tools
        get_filename_component(_vc_root "${_tools_dir}" DIRECTORY)  # <vs>/VC
        get_filename_component(_vs_root "${_vc_root}" DIRECTORY)   # <vs>
        set(ATRIUM_ARM64_VS_ROOT "${_vs_root}" CACHE PATH "VS root with the ARM64 toolset")
    endif()
endforeach()

if(NOT ATRIUM_ARM64_MSVC)
    message(FATAL_ERROR
        "ARM64 toolset not found. Install 'MSVC v143 - VS 2022 C++ ARM64 build tools' "
        "(component Microsoft.VisualStudio.Component.VC.Tools.ARM64) or set "
        "-DATRIUM_ARM64_VS_ROOT=<VS install dir>.")
endif()

file(TO_CMAKE_PATH "${ATRIUM_ARM64_VS_ROOT}" ATRIUM_ARM64_VS_ROOT)

# Windows SDK root. "C:/Program Files (x86)/..." contains parentheses, which
# confuse file(GLOB); the environment variable is preferred when it is set.
set(ATRIUM_ARM64_SDK_ROOT "C:/Program Files (x86)/Windows Kits/10")
if(DEFINED ENV{WindowsSdkDir} AND NOT "$ENV{WindowsSdkDir}" STREQUAL "")
    set(ATRIUM_ARM64_SDK_ROOT "$ENV{WindowsSdkDir}")
endif()
file(TO_CMAKE_PATH "${ATRIUM_ARM64_SDK_ROOT}" ATRIUM_ARM64_SDK_ROOT)

# The import libraries ship per architecture (Lib/<ver>/um/arm64); the headers
# themselves are shared across architectures.
#
# file(GLOB) cannot walk "C:/Program Files (x86)/..." because of the
# parentheses, so the SDK version is taken from the environment when present
# and otherwise looked up through a small directory listing.
if(NOT ATRIUM_ARM64_SDK AND DEFINED ENV{WindowsSDKVersion} AND NOT "$ENV{WindowsSDKVersion}" STREQUAL "")
    set(ATRIUM_ARM64_SDK "$ENV{WindowsSDKVersion}")
endif()

if(NOT ATRIUM_ARM64_SDK)
    file(GLOB _sdk_versions LIST_DIRECTORIES true "${ATRIUM_ARM64_SDK_ROOT}/Lib/*")
    list(SORT _sdk_versions)
    list(REVERSE _sdk_versions)   # newest first
    foreach(_v IN LISTS _sdk_versions)
        get_filename_component(_sdk_ver "${_v}" NAME)
        if(IS_DIRECTORY "${ATRIUM_ARM64_SDK_ROOT}/Lib/${_sdk_ver}/um/arm64"
           AND EXISTS "${ATRIUM_ARM64_SDK_ROOT}/Include/${_sdk_ver}/um/windows.h")
            set(ATRIUM_ARM64_SDK "${_sdk_ver}" CACHE STRING "Windows SDK version for the ARM64 build")
            break()
        endif()
    endforeach()
endif()

if(NOT ATRIUM_ARM64_SDK)
    message(FATAL_ERROR
        "No Windows SDK with ARM64 libraries found under ${ATRIUM_ARM64_SDK_ROOT}/Lib. "
        "Set -DATRIUM_ARM64_SDK=<version> (for example 10.0.26100.0).")
endif()

set(CMAKE_SYSTEM_NAME Windows)
set(CMAKE_SYSTEM_PROCESSOR ARM64)

set(CMAKE_C_COMPILER   "${ATRIUM_ARM64_MSVC}/bin/Hostx64/arm64/cl.exe")
set(CMAKE_CXX_COMPILER "${ATRIUM_ARM64_MSVC}/bin/Hostx64/arm64/cl.exe")
set(CMAKE_RC_COMPILER  "${ATRIUM_ARM64_SDK_ROOT}/bin/${ATRIUM_ARM64_SDK}/x64/rc.exe")

# The resource compiler and mt.exe run on the x64 host and emit ARM64 objects.
set(CMAKE_MT "${ATRIUM_ARM64_MSVC}/bin/Hostx64/arm64/mt.exe")

# No try_run: the ARM64 binary cannot execute on the x64 build host.
set(CMAKE_TRY_COMPILE_TARGET_TYPE STATIC_LIBRARY)

# Point the compiler at the ARM64 target libraries and the matching SDK.
#
# The SDK lives under "C:/Program Files (x86)/...", so the paths carry spaces.
# Quoting inside CMAKE_*_FLAGS_INIT does not survive: CMake removes the quotes
# and cl.exe then splits the path at the space. The include and library paths
# are therefore passed through the INCLUDE and LIB environment variables,
# which cl.exe reads itself and which handle spaces correctly.
set(ATRIUM_ARM64_INCLUDE
    "${ATRIUM_ARM64_MSVC}/include"
    "${ATRIUM_ARM64_SDK_ROOT}/Include/${ATRIUM_ARM64_SDK}/um"
    "${ATRIUM_ARM64_SDK_ROOT}/Include/${ATRIUM_ARM64_SDK}/shared"
    "${ATRIUM_ARM64_SDK_ROOT}/Include/${ATRIUM_ARM64_SDK}/winrt"
    "${ATRIUM_ARM64_SDK_ROOT}/Include/${ATRIUM_ARM64_SDK}/cppwinrt"
    "${ATRIUM_ARM64_SDK_ROOT}/Include/${ATRIUM_ARM64_SDK}/ucrt")

set(ATRIUM_ARM64_LIB
    "${ATRIUM_ARM64_MSVC}/lib/arm64"
    "${ATRIUM_ARM64_SDK_ROOT}/Lib/${ATRIUM_ARM64_SDK}/um/arm64"
    "${ATRIUM_ARM64_SDK_ROOT}/Lib/${ATRIUM_ARM64_SDK}/ucrt/arm64")

set(ENV{INCLUDE} "${ATRIUM_ARM64_INCLUDE}")
set(ENV{LIB} "${ATRIUM_ARM64_LIB}")
set(CMAKE_SHARED_LINKER_FLAGS_INIT "${CMAKE_EXE_LINKER_FLAGS_INIT}")
set(CMAKE_MODULE_LINKER_FLAGS_INIT "${CMAKE_EXE_LINKER_FLAGS_INIT}")
