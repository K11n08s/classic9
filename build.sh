#!/bin/bash
# Builds the requested packages (default: all of them) into ./dist.
#   ./build.sh                 -> all-in-one + every single module
#   ./build.sh slider          -> only the Slide to Unlock package
set -e
cd "$(dirname "$0")"
PACKAGES="${*:-all slider clock notifications passcode music locksound call siri volume}"
mkdir -p dist

value() { sed -n "s/^$1 = //p" "Packages/$2/package.mk"; }

for pkg in $PACKAGES; do
    [ -f "Packages/$pkg/package.mk" ] || { echo "Unknown package: $pkg"; exit 1; }
    tweak=$(value C9_TWEAK "$pkg")
    prefs=$(value C9_PREFS "$pkg")
    title=$(value C9_ENTRY_TITLE "$pkg")
    module=$(value C9_ROOT_MODULE "$pkg")
    echo "==> Building $pkg ($tweak)"

    # Files that differ per package are generated here and not kept in git.
    rm -f ./*.plist control
    cp "Packages/$pkg/control" control
    cp "Packages/$pkg/Filter.plist" "$tweak.plist"

    sed "s/@PREFS@/$prefs/g" Prefs/Info.plist.in > Prefs/Resources/Info.plist

    entry_dir="Prefs/layout/Library/PreferenceLoader/Preferences"
    rm -rf Prefs/layout && mkdir -p "$entry_dir"
    module_line=""
    [ -n "$module" ] && module_line="c9Module = $module;"
    printf '{ entry = { bundle = %s; cell = PSLinkCell; detail = C9RootListController; icon = icon.png; isController = 1; label = "%s"; %s }; }\n' \
        "$prefs" "$title" "$module_line" > "$entry_dir/$prefs.plist"

    # Package-level files: the lock sound ships only where the module is included.
    rm -rf layout
    if sed -n "s/^C9_MODULES = //p" "Packages/$pkg/package.mk" | grep -qw LockSound; then
        mkdir -p "layout/Library/Application Support/classic9"
        cp Modules/LockSound/Resources/lock.caf "layout/Library/Application Support/classic9/lock.caf"
    fi

    # Original iOS 9 images, one folder per module.
    for name in $(value C9_MODULES "$pkg"); do
        [ -d "Resources/iOS9/$name" ] || continue
        mkdir -p "layout/Library/Application Support/classic9/iOS9/$name"
        cp "Resources/iOS9/$name/"*.png "layout/Library/Application Support/classic9/iOS9/$name/"
    done

    rm -rf build-debs
    make clean package FINALPACKAGE=1 C9_PACKAGE="$pkg"
    mv build-debs/*.deb dist/
done

rm -f ./*.plist control Prefs/Resources/Info.plist
rm -rf Prefs/layout layout
echo "==> Done:"
ls -1 dist
