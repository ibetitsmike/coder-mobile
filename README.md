# Coder Mobile

Native clients for [Coder](https://github.com/coder/coder) Agents and workspaces.
Chat with agents, review changes and manage workspaces from a phone or tablet.

Choose **Try the Demo** on Welcome to explore either app without signing in.
Both clients use their normal screens with a local, fictional deployment.
**Settings > Exit Demo** ends the session and discards its changes.

| Client | Open | Build and test |
| --- | --- | --- |
| iOS and iPadOS | `ios/CoderApp/CoderApp.xcodeproj` in Xcode | [iOS guide](ios/README.md) |
| Android | `android/` in Android Studio | [Android guide](android/README.md) |

Keep `shared/` alongside the client you build. Neither client requires the
other platform's toolchain. Run platform commands from `ios/` or `android/`.

## Shared resources

- `shared/demo/assets/demo/` holds the synthetic deployment and scripted replies bundled by both clients.
- [Wire fixtures](shared/fixtures/README.md) are test inputs, not app assets.
- `shared/fixtures/contracts/` pairs synthetic wire inputs with expected results.
  Both native test suites run the same context usage cases.
- `shared/rendering/assets/` contains Shiki and Mermaid. Swift Package Manager
  and Gradle bundle the same files. Normal builds do not need Node.
- `shared/goldens/` contains syntax highlighting examples and expected tokens.

Run these checks from the repository root with Node and npm installed when
changing rendering resources or the generated file type tables:

```sh
tools/shiki/build.sh --check
tools/mermaid/build.sh --check
tools/worddiff/goldens.sh --check
```

The [implementation handoff](handoff/README.md) and [decisions](DECISIONS.md)
document the pinned web behavior and iOS design.

## Backlog

Use GitHub Issues for bug reports, feature requests and
planned work. Search for an existing issue first. Include the affected
platform, app version and steps to reproduce. Remove personal data,
deployment URLs, credentials and private conversation content from reports
and screenshots. Do not post security vulnerabilities in public issues.

## License

GNU Affero General Public License v3.0. See [LICENSE](LICENSE) and
[third-party notices](THIRD-PARTY-NOTICES.md).
