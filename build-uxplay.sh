#!/bin/zsh
# Builds UxPlay (open-source AirPlay mirroring receiver) into ./uxplay-build.
# Needs: brew install gstreamer libplist openssl@3 cmake pkgconf
set -e
DIR=${0:A:h}
[[ -d "$DIR/uxplay-src" ]] || git clone --depth 1 https://github.com/FDH2/UxPlay "$DIR/uxplay-src"
mkdir -p "$DIR/uxplay-build"; rm -f "$DIR/uxplay-build/CMakeCache.txt"   # folder may have moved
cd "$DIR/uxplay-build"
BREW=$(brew --prefix)   # /opt/homebrew on Apple Silicon, /usr/local on Intel
export PKG_CONFIG_PATH="$BREW/opt/openssl@3/lib/pkgconfig:$BREW/lib/pkgconfig"
cmake "$DIR/uxplay-src" -DCMAKE_BUILD_TYPE=Release >/dev/null
make -j"$(sysctl -n hw.ncpu)" 2>&1 | grep -E "error|warning: unused|Built target" || true
[[ -x uxplay ]] && echo "Built $DIR/uxplay-build/uxplay"
