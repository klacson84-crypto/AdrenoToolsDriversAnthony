# AdrenoToolsDriversAnthony

Custom Mesa Turnip Vulkan driver build workflow for **Adreno 640** (`vayu` / Poco X3 Pro) aimed at stability and smoother frame pacing.

## Included in This Repo
- `turnip_builder.sh`: Builds `turnip` and `turnip-sync` variants using Android NDK (`android-ndk-r29`, API 34), `ccache`, `ld.lld`, Release mode, and Link Time Optimization (`-Db_lto=true`), with safe patch handling.
- `.github/workflows/build.yml`: Runs the build on GitHub Actions (`workflow_dispatch`) and uploads the compiled `.zip` driver packages as workflow artifacts.

# AdrenoToolsDriversAnthony

Mesa Turnip Vulkan driver build workflow for Adreno 640 (`vayu` / Poco X3 Pro) using GitHub Actions and Android NDK (`r29`, API 34).

## Testing Notes
- Clear shader cache after switching drivers so initial compilation settles.
- Test with minimal mod hooks or overlays first if diagnosing stability or `VK_ERROR_DEVICE_LOST` issues.
- Locking frame rate (such as 30 FPS on demanding ports) helps keep frame times consistent and reduce thermal throttling.
