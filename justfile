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
    xcrun actool assets/AppIcon.icon --compile {{app}}/Contents/Resources \
        --platform macosx --minimum-deployment-target 14.0 --app-icon AppIcon \
        --output-partial-info-plist /dev/null >/dev/null
    codesign --force --sign - {{app}}
    pkill -x lx || true
    mkdir -p ~/Applications
    rm -rf ~/Applications/lx.app
    cp -R {{app}} ~/Applications/lx.app
    open ~/Applications/lx.app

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
