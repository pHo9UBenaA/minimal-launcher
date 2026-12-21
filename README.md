# Mac Command Palette

A native macOS command palette in development. The current app is a menu bar shell with a Quit action. The [architecture](docs/architecture.md) describes the planned features and permissions.

## Development

Use macOS 26.5 or later and a Swift 6 toolchain with the macOS 26.5 SDK or newer. Run from the repository root:

```sh
swift build -c release
Scripts/test
```

`Scripts/test` passes arguments to Swift Testing via SwiftPM and resolves the standalone Command Line Tools framework paths. Use `Scripts/test --enable-code-coverage` to collect coverage. The default suite includes seeded retention checks and randomized UTF-8 query inputs. It does not access the system clipboard or open a browser.

`swift run PaletteApp` starts the development shell. Do not use this unbundled executable to validate sandbox permissions.

### Mutation testing

Install [Muter 17](https://github.com/muter-mutation-testing/muter/releases/tag/17) on `PATH` or place its executable at `.build/tools/muter`. Run the retention check from the repository root:

```sh
PATH="$PWD/.build/tools:$PATH" muter run --skip-update-check --skip-coverage \
  --files-to-mutate Sources/PaletteCore/ClipboardHistory/ClipboardRetention.swift
```

Expect `RelationalOperatorReplacement` to report `mutant killed (test failure)`. A build error does not count as a detected mutation.
