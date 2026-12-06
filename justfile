app := "build/lx.app"

# Build a release binary.
build:
    swift build -c release

# Assemble lx.app, sign it ad hoc, install it into ~/Applications and start it.
install: build
    rm -rf {{app}}
    mkdir -p {{app}}/Contents/MacOS
    cp "$(swift build -c release --show-bin-path)/lx" {{app}}/Contents/MacOS/lx
    cp Info.plist {{app}}/Contents/Info.plist
    mkdir -p {{app}}/Contents/Resources
    cp assets/AppIcon.icns {{app}}/Contents/Resources/AppIcon.icns
    codesign --force --sign - {{app}}
    pkill -x lx || true
    mkdir -p ~/Applications
    rm -rf ~/Applications/lx.app
    cp -R {{app}} ~/Applications/lx.app
    open ~/Applications/lx.app

# Render assets/icon.svg into assets/AppIcon.icns (needs resvg).
icon:
    #!/bin/sh
    set -eu
    set_dir="$(mktemp -d)/AppIcon.iconset"
    mkdir -p "$set_dir"
    for size in 16 32 128 256 512; do
        resvg -w $size -h $size assets/icon.svg "$set_dir/icon_${size}x${size}.png"
        resvg -w $((size * 2)) -h $((size * 2)) assets/icon.svg "$set_dir/icon_${size}x${size}@2x.png"
    done
    iconutil -c icns "$set_dir" -o assets/AppIcon.icns

test:
    swift test

lint:
    swift format lint --strict --recursive Package.swift Sources Tests

# Format Swift and Markdown.
fmt:
    swift format --in-place --recursive Package.swift Sources Tests
    rumdl fmt .

# Everything that must pass before a commit.
check: lint
    rumdl check .
    swift test
