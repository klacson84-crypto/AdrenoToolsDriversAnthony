#!/bin/bash

# Define variables
green='\033[0;32m'
red='\033[0;31m'
yellow='\033[1;33m'
nocolor='\033[0m'

BUILD_VERSION="${BUILD_VERSION:-adreno640-smooth-v1}"
deps="git meson ninja patchelf unzip curl pip flex bison zip glslang glslangValidator"
workdir="$(pwd)/turnip_workdir"
base_workdir="$(pwd)"
magiskdir="$workdir/turnip_module"
ndkver="android-ndk-r29"
ndk="$workdir/$ndkver/toolchains/llvm/prebuilt/linux-x86_64/bin"
sdkver="34"
mesasrc="https://github.com/whitebelyash/mesa-unified"
srcfolder="mesa"

set -uo pipefail

run_all(){
	echo "====== Begin building TU V$BUILD_VERSION for Adreno 640 (Smooth & Stable)! ======"
	echo "Current directory: $base_workdir"
	check_deps || return 1
	prepare_workdir || return 1

	# Build base turnip first
	build_lib_for_android "turnip/gen8" "turnip" "no" || return 1

	# Build turnip-sync (applies patches only if valid files exist in ./patches)
	build_lib_for_android "turnip/gen8" "turnip-sync" "apply" || return 1
}

check_deps(){
	echo "Checking system for required Dependencies ..."
	deps_missing=0
	for deps_chk in $deps; do
		if command -v "$deps_chk" >/dev/null 2>&1 ; then
			echo -e "$green - $deps_chk found $nocolor"
		else
			echo -e "$red - $deps_chk not found, can't continue. $nocolor"
			deps_missing=1
		fi
	done

	if [ "$deps_missing" -eq 1 ]; then
		echo -e "$red Please install missing dependencies $nocolor"
		return 1
	fi

	if command -v ccache >/dev/null 2>&1 ; then
		use_ccache=1
		echo -e "$green - ccache found (enabled) $nocolor"
	else
		use_ccache=0
		echo -e "$yellow - ccache not found (compiling without ccache) $nocolor"
	fi

	echo "Installing python Mako dependency (if missing) ..."
	pip install --break-system-packages mako 2>/dev/null || pip install mako >/dev/null 2>&1 || true
}

prepare_workdir(){
	echo "Preparing work directory ..."
	mkdir -p "$workdir" || return 1
	cd "$workdir" || return 1

	if [ ! -d "$ndk/aarch64-linux-android${sdkver}-clang" ]; then
		if [ ! -f "$workdir/${ndkver}-linux.zip" ]; then
			echo "Downloading android-ndk from google server ..."
			curl -fL "https://dl.google.com/android/repository/${ndkver}-linux.zip" --output "$workdir/${ndkver}-linux.zip" || return 1
		fi
		echo "Extracting android-ndk ..."
		rm -rf "$workdir/$ndkver"
		unzip -q "$workdir/${ndkver}-linux.zip" -d "$workdir" || return 1
	fi

	if [ ! -d "$workdir/$srcfolder/.git" ]; then
		echo "Downloading mesa source ..."
		rm -rf "$workdir/$srcfolder"
		git clone "$mesasrc" --depth=1 --no-single-branch "$workdir/$srcfolder" || return 1
	fi

	cd "$workdir/$srcfolder" || return 1
}

apply_patch_safe() {
	local patch_file="$1"
	echo "Checking patch: $patch_file"
	if git apply --check "$patch_file" 2>/dev/null; then
		git apply "$patch_file" || return 1
		echo -e "$green Applied patch: $patch_file $nocolor"
	else
		echo -e "$yellow Skipping incompatible/already-applied patch: $patch_file $nocolor"
	fi
}

# $1 - real branch, $2 - escaped branch name, $3 - "apply" or "no"
build_lib_for_android(){
	local branch="$1"
	local out_tag="$2"
	local do_patch="${3:-no}"

	echo "==== Building Mesa on origin/$branch ($out_tag) ===="
	cd "$workdir/$srcfolder" || return 1
	git fetch origin "$branch" --depth=1 2>/dev/null || true
	git checkout --force "origin/$branch" || return 1
	git clean -fd || return 1

	if [ "$do_patch" = "apply" ] && [ -d "$base_workdir/patches" ]; then
		shopt -s nullglob
		local patch_files=("$base_workdir/patches"/*)
		shopt -u nullglob
		if [ "${#patch_files[@]}" -gt 0 ]; then
			for patch in "${patch_files[@]}"; do
				[ -f "$patch" ] || continue
				apply_patch_safe "$patch" || return 1
			done
		else
			echo -e "$yellow No patch files found in $base_workdir/patches (continuing cleanly) $nocolor"
		fi
	fi

	echo "Pushing TU_VERSION..."
	mkdir -p ./src/freedreno/vulkan
	cat <<EOF > ./src/freedreno/vulkan/tu_version.h
#define TUGEN8_DRV_VERSION "v$BUILD_VERSION"
EOF

	mkdir -p "$workdir/bin"
	ln -sf "$ndk/clang" "$workdir/bin/cc"
	ln -sf "$ndk/clang++" "$workdir/bin/c++"
	export PATH="$workdir/bin:$ndk:$PATH"
	export AR="$ndk/llvm-ar"
	export RANLIB="$ndk/llvm-ranlib"
	export STRIP="$ndk/llvm-strip"
	export OBJDUMP="$ndk/llvm-objdump"
	export OBJCOPY="$ndk/llvm-objcopy"
	export LDFLAGS="-fuse-ld=lld"

	if [ "$use_ccache" -eq 1 ]; then
		c_cmd="['ccache', '$ndk/aarch64-linux-android${sdkver}-clang']"
		cpp_cmd="['ccache', '$ndk/aarch64-linux-android${sdkver}-clang++', '-fno-exceptions', '-fno-unwind-tables', '-fno-asynchronous-unwind-tables', '--start-no-unused-arguments', '-static-libstdc++', '--end-no-unused-arguments']"
		host_c_cmd="['ccache', 'clang']"
		host_cpp_cmd="['ccache', 'clang++']"
	else
		c_cmd="['$ndk/aarch64-linux-android${sdkver}-clang']"
		cpp_cmd="['$ndk/aarch64-linux-android${sdkver}-clang++', '-fno-exceptions', '-fno-unwind-tables', '-fno-asynchronous-unwind-tables', '--start-no-unused-arguments', '-static-libstdc++', '--end-no-unused-arguments']"
		host_c_cmd="['clang']"
		host_cpp_cmd="['clang++']"
	fi

	rm -rf "$workdir/$srcfolder/build-android-aarch64" "/tmp/turnip-$out_tag"
	mkdir -p "/tmp/turnip-$out_tag/lib" || return 1

	cat <<EOF > "$workdir/$srcfolder/android-aarch64.txt"
[binaries]
ar = '$ndk/llvm-ar'
c = $c_cmd
cpp = $cpp_cmd
c_ld = '$ndk/ld.lld'
cpp_ld = '$ndk/ld.lld'
strip = '$ndk/llvm-strip'
pkg-config = ['env', 'PKG_CONFIG_LIBDIR=$ndk/pkg-config', '/usr/bin/pkg-config']

[host_machine]
system = 'android'
cpu_family = 'aarch64'
cpu = 'armv8'
endian = 'little'
EOF

	cat <<EOF > "$workdir/$srcfolder/native.txt"
[build_machine]
c = $host_c_cmd
cpp = $host_cpp_cmd
ar = 'llvm-ar'
strip = 'llvm-strip'
c_ld = 'ld.lld'
cpp_ld = 'ld.lld'
system = 'linux'
cpu_family = 'x86_64'
cpu = 'x86_64'
endian = 'little'
EOF

	echo "Configuring build with Meson (Release + LTO)..."
	meson setup "$workdir/$srcfolder/build-android-aarch64" \
		--cross-file "$workdir/$srcfolder/android-aarch64.txt" \
		--native-file "$workdir/$srcfolder/native.txt" \
		--prefix "/tmp/turnip-$out_tag" \
		-Dbuildtype=release \
		-Db_lto=true \
		-Dstrip=true \
		-Dplatforms=android \
		-Dvideo-codecs= \
		-Dplatform-sdk-version="$sdkver" \
		-Dandroid-stub=true \
		-Dgallium-drivers= \
		-Dvulkan-drivers=freedreno \
		-Dvulkan-beta=true \
		-Dfreedreno-kmds=kgsl \
		-Degl=disabled \
		-Dandroid-libbacktrace=disabled || return 1

	echo "Compiling with Ninja..."
	ninja -C "$workdir/$srcfolder/build-android-aarch64" install || return 1

	if [ ! -f "/tmp/turnip-$out_tag/lib/libvulkan_freedreno.so" ]; then
		echo -e "$red libvulkan_freedreno.so not generated! $nocolor"
		return 1
	fi

	cd "/tmp/turnip-$out_tag/lib" || return 1
	cat <<EOF > "meta.json"
{
  "schemaVersion": 1,
  "name": "Turnip Adreno 640 Smooth ($out_tag) v$BUILD_VERSION",
  "description": "LTO-optimized Mesa Turnip driver from $branch branch for Adreno 640 / Poco X3 Pro (API $sdkver)",
  "author": "whitebelyash",
  "packageVersion": "1",
  "vendor": "Mesa",
  "driverVersion": "Vulkan 1.4.335",
  "minApi": 28,
  "libraryName": "libvulkan_freedreno.so"
}
EOF

	rm -f "/tmp/turnip-a640-${out_tag}-V${BUILD_VERSION}.zip"
	zip -q "/tmp/turnip-a640-${out_tag}-V${BUILD_VERSION}.zip" libvulkan_freedreno.so meta.json || return 1

	echo -e "$green Done: /tmp/turnip-a640-${out_tag}-V${BUILD_VERSION}.zip $nocolor"
}

run_all
