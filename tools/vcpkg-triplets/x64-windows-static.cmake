# Same as vcpkg's stock x64-windows-static, minus the Debug variants: nothing here links them,
# and skipping them roughly halves the codec build.
set(VCPKG_TARGET_ARCHITECTURE x64)
set(VCPKG_CRT_LINKAGE static)
set(VCPKG_LIBRARY_LINKAGE static)
set(VCPKG_BUILD_TYPE release)
