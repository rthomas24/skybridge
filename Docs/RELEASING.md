# Make the download

`scripts/package.sh` builds the disk image for other people. It publishes nothing.

| Command | Result |
|---|---|
| `scripts/package.sh check` | Lists what is still missing for a release. Changes nothing. |
| `scripts/package.sh release` | `dist/release/Skybridge-<version>.dmg` and its SHA-256, only after every check has passed. |
| `scripts/package.sh verify <file>` | Checks a finished release image again. |
| `scripts/package.sh local` | `dist/local-test/LOCAL-TEST-ONLY-….dmg`. Ad hoc signed, with its own name and identifier. Never give it to users. |

## Needed once, by the Account Holder

1. Accept any pending agreement at <https://developer.apple.com/account>.
2. [Create a Developer ID Application certificate](https://developer.apple.com/help/account/certificates/create-developer-id-certificates/)
   on the Mac that makes the release. An Apple Development certificate cannot sign a
   download.
3. Save notary credentials in the keychain. The command asks for the Apple Account, Team ID
   and an app-specific password: `xcrun notarytool store-credentials skybridge-notary`

4. Create the key that signs updates: `.build/artifacts/sparkle/Sparkle/bin/generate_keys`.
   The private half goes into the login keychain and must never be committed or shared. Put
   the public half it prints into `Resources/sparkle-public-key.txt` and commit that. Keep a
   backup of the private key somewhere safe (`generate_keys -x <file>` exports it).

## What a release does

It builds for arm64 and x86_64 with macOS 14.0 as the minimum, and signs with the hardened
runtime and a secure timestamp. The app is notarized and stapled first, then the disk image
around it, so both open without a network connection. Last, it checks both signatures and
tickets, and asks Gatekeeper to assess them.

Set `SKYBRIDGE_VERSION` for each release. The build number is the number of commits.

## Before publishing

- Download the image with a browser on a Mac that has never run Skybridge, and follow
  [INSTALL.md](INSTALL.md) word for word. Files copied locally skip Gatekeeper's first-open check.
- Try macOS 14 and an Intel Mac.
- Decide on a license. Without one, people have no stated terms for using the app or code.

## Publish

Push the commit you built from first. Create the release as a draft, which only people with
write access can see, and do the download check above on the draft's file:

    gh release create v0.1.0 dist/release/Skybridge-0.1.0.dmg dist/release/Skybridge-0.1.0.dmg.sha256 \
        dist/release/appcast.xml \
        --draft --target "$(git rev-parse HEAD)" --title "Skybridge 0.1.0" --notes-file <notes>

Then publish it with `gh release edit v0.1.0 --draft=false`. This is the public step.
Installed copies read `appcast.xml` from the newest published release, so upload it with every
release and keep the tag as `v` plus the version, such as `v0.2.0`. Drafts and pre-releases
are not offered to anyone. The build number must go up each time; it is the commit count.
