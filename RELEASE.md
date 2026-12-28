# Releasing ComfySocks

Use a Mac with Xcode, GitHub CLI access to binoio/ComfySocks, a Developer ID Application certificate, a notarytool Keychain profile and the original Sparkle private key in Keychain. Restore these separately. Set COMFYSOCKS_SIGN_IDENTITY and COMFYSOCKS_NOTARY_PROFILE to override the defaults. Legacy SOCKYSTICK variables still work.

Starting with 1.2.1, release on Apple silicon. The script builds arm64 and thins embedded Sparkle binaries before signing. Verify the published ZIP contains only arm64 Mach-O files. Keep the arm64 hardware requirement on each new feed entry and leave 1.2.0 available for Intel Macs.

1. Match VERSION, MARKETING_VERSION and CURRENT_PROJECT_VERSION in ComfySocks.xcodeproj/project.pbxproj. Add both Markdown and HTML notes in ReleaseNotes/ComfySocks-X.Y.Z.*.
2. Run the checks below. UI tests require macOS automation access. Screen capture requires Screen Recording access. Inspect docs/images/main-window.png for private data before staging it.
3. Confirm notarization was accepted, the ticket was stapled and docs/appcast.xml contains the new signed enclosure. Verify the archive URL, size and signature. Keep the original bundle ID, Keychain service, preferences and Sparkle public key.
4. Merge the tested app changes and publish the ZIP from that commit before distributing the updated feed. The packaging script does not tag or publish.

```zsh
zsh Scripts/check.sh
zsh Scripts/test.sh --ui
zsh Scripts/release.sh
spctl -a -vv -t exec dist/ComfySocks.app
zsh Scripts/screenshots.sh --local
```

From the merged release commit run

```zsh
version=$(cat VERSION)
gh release create "v$version" "dist/ComfySocks-$version.zip" --target "$(git rev-parse HEAD)" --title "ComfySocks $version" --notes-file "ReleaseNotes/ComfySocks-$version.md"
```

Publish the generated feed through a follow-up pull request and verify the download from https://bino.io/ComfySocks/appcast.xml.
