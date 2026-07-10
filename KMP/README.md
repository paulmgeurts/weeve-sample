# Weeve shared Kotlin module

`shared` produces a static `WeeveShared.xcframework` for iOS device,
iOS simulator, and Apple-silicon macOS, plus an Android library.

Use the repository scripts from the project root:

```bash
./Scripts/build-kmp.sh release
./Scripts/test-kmp.sh
```

The build script copies the generated XCFramework into the ignored
`Packages/WeeveKMP/Artifacts` directory. Run it before resolving the local
Swift package on a fresh checkout.

Swift-facing suspend entry points are top-level Kotlin functions. This lets
Swift 6 call SKIE's native async wrappers without treating a persistent
Kotlin object as `Sendable`. Long-lived implementation state remains behind
the Kotlin facade, and Swift actor adapters serialize lifecycle access.
