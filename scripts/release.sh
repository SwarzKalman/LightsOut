#!/bin/zsh
# Builds build/LightsOutPlus.dmg for both processor types and writes appcast.xml. It does not publish anything.
#
#   scripts/release.sh          signed, checked by Apple, ready to publish
#   scripts/release.sh --trial  only for trying the build on this Mac
#
# Needs a "Developer ID Application" certificate, the Sparkle key in the keychain, and once:
#   xcrun notarytool store-credentials LightsOut --team-id J2X3H4YW77
set -euo pipefail
cd "${0:A:h}/.."

team=J2X3H4YW77
name="LightsOut Plus"
out=build
dmg=$out/LightsOutPlus.dmg
trial=${1:-}
[[ -z $trial || $trial == --trial ]] || { print -u2 "Unknown option: $trial"; exit 2 }

if [[ -z $trial ]]; then
    security find-identity -v -p codesigning | grep -q "Developer ID Application.*($team)" ||
        { print -u2 "There is no \"Developer ID Application\" certificate in the keychain."; exit 1 }
    xcrun notarytool history --keychain-profile LightsOut >/dev/null ||
        { print -u2 "The login for Apple's check is missing, see the top of this script."; exit 1 }
fi

rm -rf $out/LightsOut.xcarchive $out/export $out/dmg $out/LightsOutPlus.zip $dmg
mkdir -p $out/dmg

print "Building…"
xcodebuild archive -quiet -project LightsOut.xcodeproj -scheme LightsOut -destination 'generic/platform=macOS' \
    -derivedDataPath $out/DerivedData -archivePath $out/LightsOut.xcarchive
app="$out/LightsOut.xcarchive/Products/Applications/$name.app"

# Waits for Apple's answer, and fails if it is not "Accepted".
notarize() {
    local answer=$(xcrun notarytool submit "$1" --keychain-profile LightsOut --wait --output-format json)
    print "$answer"
    [[ $answer == *'"Accepted"'* ]]
}

if [[ -z $trial ]]; then
    cat > $out/export.plist <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
    <key>method</key><string>developer-id</string>
    <key>teamID</key><string>$team</string>
    <key>signingStyle</key><string>manual</string>
    <key>signingCertificate</key><string>Developer ID Application</string>
</dict></plist>
PLIST
    xcodebuild -exportArchive -quiet -archivePath $out/LightsOut.xcarchive -exportPath $out/export -exportOptionsPlist $out/export.plist
    app="$out/export/$name.app"
    print "Apple checks the app…"
    ditto -c -k --keepParent "$app" $out/LightsOutPlus.zip
    notarize $out/LightsOutPlus.zip
    xcrun stapler staple -q "$app"
fi

codesign --verify --deep --strict "$app"
archs=$(lipo -archs "$app/Contents/MacOS/$name")
[[ $archs == *arm64* && $archs == *x86_64* ]] || { print -u2 "Only built for $archs."; exit 1 }
version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
build=$(plutil -extract CFBundleVersion raw "$app/Contents/Info.plist")

ditto "$app" "$out/dmg/$name.app"
ln -s /Applications $out/dmg/Applications
hdiutil create -quiet -volname "$name" -srcfolder $out/dmg -format UDZO -ov $dmg

if [[ -n $trial ]]; then
    print "Trial build of $version: $dmg"
    exit
fi

print "Apple checks the disk image…"
codesign --sign "Developer ID Application" --timestamp $dmg
notarize $dmg
xcrun stapler staple -q $dmg
spctl --assess --type open --context context:primary-signature $dmg

# The app only installs updates signed with the Sparkle key.
signature=$($out/DerivedData/SourcePackages/artifacts/sparkle/Sparkle/bin/sign_update $dmg)
[[ $signature == *sparkle:edSignature=* ]]
cat > appcast.xml <<XML
<?xml version="1.0" standalone="yes"?>
<rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle" version="2.0">
    <channel>
        <title>$name</title>
        <item>
            <title>$version</title>
            <pubDate>$(LC_ALL=C date '+%a, %d %b %Y %H:%M:%S %z')</pubDate>
            <sparkle:version>$build</sparkle:version>
            <sparkle:shortVersionString>$version</sparkle:shortVersionString>
            <sparkle:minimumSystemVersion>13.5</sparkle:minimumSystemVersion>
            <enclosure url="https://github.com/SwarzKalman/LightsOut/releases/download/v$version/LightsOutPlus.dmg" type="application/octet-stream" $signature/>
        </item>
    </channel>
</rss>
XML
xmllint --noout appcast.xml
print "Ready: $dmg, version $version. Publish it as v$version before pushing appcast.xml."
