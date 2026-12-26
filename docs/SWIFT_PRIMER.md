# Swift for people who write something else

For a developer who is at home with a shell, git and one of Python, TypeScript with Svelte, or OpenTofu, and has never written Swift or opened Xcode. The first half is enough Swift to read this repository, taught with its own code. The second half is [one whole change by hand](#one-change-by-hand): find the file, write the test, make it pass, see it on a simulated phone.

What the app's parts are is in [CODEBASE.md](CODEBASE.md). Installing the tools is in [QUICKSTART.md](QUICKSTART.md#prerequisites).

## Read this first

Three things explain most of what looks odd.

- **Swift is compiled and strictly typed.** Most mistakes that Python finds when a line runs, Swift finds before anything runs. Types are often left out because the compiler works them out, not because there are none. In this repository a warning fails the build too.
- **Nothing is null unless its type says so.** `Double` always holds a number. `Double?` may hold none, and the compiler makes you deal with that.
- **Most values are copied, not shared.** Assigning a `struct` gives a copy, so changing one cannot change another part of the program.

Almost all the logic is in a *package*, `Packages/MedataKit`, which builds and tests from a terminal like a Python or npm package. Only the screens need an iPhone or a simulated one.

### Symbols

| Swift | Meaning | Nearest thing you know |
| --- | --- | --- |
| `let x` / `var x` | Cannot / can be assigned again | TypeScript's `const` / `let`; a `let` struct cannot be changed inside either |
| `func f(_ a: Int, at b: Date) -> String` | Called as `f(1, at: now)`. Arguments have names at the call; `_` means none | Python keyword arguments, but required and in order |
| `x?.y`, `x ?? y` | Go on only if there is a value; or use `y` | The same in TypeScript |
| `x!` | Take the value, crash if there is none | TypeScript's `!`, but checked when it runs |
| `{ $0 * 2 }` | A *closure*, an inline function. `$0` is its first argument | `lambda x: x * 2`, `x => x * 2` |
| `list.filter { $0 > 1 }` | A closure given last goes outside the brackets | `list.filter(x => x > 1)` |
| `\.time` | A *key path*, a reference to a property | `operator.attrgetter("time")` |
| `"\(n) g"` | A value in a string | `f"{n} g"`, `` `${n} g` `` |
| `1...5`, `1..<5` | 1 to 5, 1 to 4 | `range(1, 6)`, `range(1, 5)` |
| `.low` | `GlucoseStatus.low`, where the type is already known | None |
| `@Something` | An *attribute* or a *macro*: changes how what follows is compiled | A Python decorator, applied when compiling |
| `public`, none, `private` | Seen by other modules, by this module, by this scope of this file | `export`, or its absence |
| `extension Color { … }` | Adds functions to an existing type, from any file | None that is type-checked |
| `///` | Documentation | A docstring |
| `#if DEBUG` | Compiled only in a Debug build | A build-time flag, not an `if` |

The last expression of a one-line function, `if` or `switch` is its value, so `return` is often missing.

## The language in this repository

### Optionals: a value that may be absent

A meal can have no recorded alcohol, and [`EventText.swift`](../Packages/MedataKit/Sources/Records/EventText.swift) words both cases:

```swift
public static func intakeAmount(carbs: Int, alcohol: Double?) -> String {
    alcohol.map { "\(carbs) g · \(oneDecimal($0)) std" } ?? "\(carbs) g"
}
```

`map` on an optional runs the closure only if there is a value. `??` supplies the other case. Without one of them this does not compile. Other ways to open an optional:

- `if let last = state.lastRequestAt { … }` runs the block with the value.
- `guard let last = state.lastRequestAt else { return now }` leaves the function when there is none; after it, `last` is a plain value. A `guard` is always an early exit.

An absent value matters here: "not recorded" is never treated as zero ([product rule 10](../specs/README.md#product-rules)).

### Structs and classes: copies and shared objects

A `struct` is a value. [`HandEntry.edit`](../Packages/MedataKit/Sources/Records/HandEntry.swift) changes a copy and leaves the caller's event alone:

```swift
var edited = event
edited.time = draft.time
```

In Python or TypeScript that would alter `event`. Here it cannot. A function that changes its own struct is marked `mutating`, and an argument it may change is `inout`, passed with `&`: `body(&state)`.

A `class` is shared by reference, as objects are in Python and TypeScript. The repository uses a class where several screens must see one thing, such as [`AppRouter`](../Packages/MedataKit/Sources/Navigation/AppRouter.swift), and a struct for the rest.

### Enums: one of a fixed set, with data

An `enum` is a TypeScript discriminated union. Each case may carry values. From [`GlucoseSource.swift`](../Packages/MedataKit/Sources/Glucose/GlucoseSource.swift), its comments left out:

```swift
public enum SourceState: Sendable, Equatable, Codable {
    case notConnected
    case notSelected
    case working
    case noReadingsReceived
    case notWorking(SourceFailure)
    case sensor(SensorState)
}
```

"Not working, with no reason" cannot be written. A `switch` must cover every case, so adding one makes the compiler list each place that has to handle it. That is why few switches here have a `default`.

[`CaptureFlow`](../Packages/MedataKit/Sources/Estimation/Capture/CaptureFlow.swift) is a whole feature built this way: a struct whose `handle(_ event: Event) -> [Effect]` is a reducer.

### Protocols: what a type must offer

A `protocol` is a TypeScript `interface`, or Python's `Protocol`, except that a type has to say that it conforms. The three glucose sources share this one (shortened):

```swift
public protocol GlucoseSource: Sendable {
    var id: SourceID { get }
    func start() async
    func stop() async
}
```

`public actor LibreLinkUpSource: GlucoseSource` says it conforms. `any GlucoseSource` is a value of some conforming type, known only when it runs. `some View` is one definite type that the compiler knows and you need not name.

Protocols are how tests avoid the network, the Keychain and the clock: the test hands in its own type. Look for `any CredentialStore` or `now: @Sendable () -> Date` in an `init`. There is no monkey-patching in Swift.

Some you will see everywhere: `Equatable` (has `==`), `Hashable`, `Codable` (to and from JSON), `Identifiable` (has an `id`), `Sendable` (safe to hand to another thread).

### Errors

A function that can fail is marked `throws`, and each call to it is marked `try`. `do { try … } catch { … }` is `try`/`except`. `try?` turns a failure into nil. `throws(LibreLinkUpError)` names the only type of error it throws.

### Async, actors and the main actor

`async` and `await` read as they do in Python and TypeScript. `Task { … }` starts work without waiting for it. The difference is that Swift code really runs on several threads, and the compiler refuses code in which two could touch the same data. It does that with *isolation*: each piece of changeable state belongs to one owner.

| Owner | Meaning | Example |
| --- | --- | --- |
| The *main actor* | The one thread that may touch the screen, like the browser's | `@MainActor @Observable public final class AppRouter` |
| An `actor` | A class whose state is reached by one caller at a time; from outside, with `await` | `public actor BundleStore` |
| Nobody: `nonisolated` | Holds no shared state, so runs anywhere | `nonisolated enum MealText` |

One setting surprises people. In the app and the widgets, everything belongs to the main actor unless it says `nonisolated` (`SWIFT_DEFAULT_ACTOR_ISOLATION` in the project file). In the package and in `MedataTests` it is the reverse: only what is marked `@MainActor` does. So the same line can compile in one and not the other.

While an actor waits at an `await`, another call may run on it. State read before the `await` can have changed after it.

## SwiftUI, the screens

*SwiftUI* draws the screens. As in Svelte, you describe the screen for a given state, and changing the state redraws it. There is no HTML and no CSS: a view is a struct whose `body` returns other views, and *modifiers* such as `.padding(Spacing.m)` wrap what is before them, so their order matters.

From [`SaveButton.swift`](../Medata/Shared/Components/SaveButton.swift), shortened:

```swift
struct SaveButton: View {
    private let label: String
    @State private var action = SaveAction()

    var body: some View {
        VStack(spacing: Spacing.s) {
            Button(label) { … }
                .disabled(action.isSaving)
            if action.failed {
                Text(Self.failureLine)
            }
        }
    }
}
```

| SwiftUI | Nearest thing in Svelte 5 | Note |
| --- | --- | --- |
| `let label: String` | `$props()` | Set by the parent |
| `@State private var x` | `$state` | Owned by this view. It outlives the struct, which is made again at each redraw |
| `@Binding var x`, passed as `$x` | `$bindable`, passed as `bind:x` | The `$` makes the two-way link |
| `@Observable class` | A class with `$state` fields in a `.svelte.ts` file | A view redraws when a property it read changes |
| A computed property, `var total: Int { … }` | `$derived` | Worked out at each read, not kept |
| `@Environment(AppRouter.self)` | `getContext` | Put in by `.environment(…)` in `MedataApp.swift` |
| `.task { … }` | `onMount` with an async body | Cancelled when the view goes |
| `.onChange(of: x) { … }` | `$effect` | Names what it follows |
| `ForEach(list, id: \.id)` | `{#each list as item (item.id)}` | |

Here a view holds as little logic as possible. The decisions are in a model beside it (`RecordsModel` for `RecordsPage`) or in the package, where a test can reach them without a screen.

If you know OpenTofu, `body` is like configuration: it declares the result, and the system works out what to change. There is no plan to approve; it applies at once.

## The tools

| Tool | What it is | Beside what you know |
| --- | --- | --- |
| Swift Package Manager, `swift build`, `swift test` | Builds and tests a package from a terminal | pip and pytest, or npm |
| `Package.swift` | The package's modules, what each may import, and its dependencies. It is Swift code | `pyproject.toml`, `package.json` |
| `.build/` | Downloaded dependencies and compiled code, beside each package | `.venv`, `node_modules`. Safe to delete |
| `Package.resolved` | The exact dependency versions this checkout chose | A lock file, but **not in git** here, so a fresh checkout takes the newest version `Package.swift` allows |
| `Medata.xcodeproj` | The *Xcode project*, which turns the screens and the package into an app | A bundler's configuration |
| *Target* | One thing it builds: `Medata`, `MedataWidgets` and two sets of tests | A build output |
| *Scheme* | Which targets to build, run and test together. Use `Medata`; Xcode also lists one for each module | A named script in `package.json` |
| *Configuration* | `Debug` (quick to build, has the test hooks) or `Release` (optimised). Set in `Config/*.xcconfig` | A `.tfvars` file for each environment |
| `xcodebuild` | Builds the project from a terminal. `make` calls it for you | `npm run build` |
| *Simulator* | A simulated iPhone on the Mac, driven by `xcrun simctl`. No camera, depth sensor or Neural Engine | A dev server and browser, but it keeps its data between runs |
| *Signing* | A phone runs only code signed by an Apple developer team. The simulator needs none | None |
| `.build/DerivedData/` | Where `make` puts what Xcode builds. Xcode itself uses `~/Library/Developer/Xcode/DerivedData` | `dist/` |

There are two dependencies in all: GRDB, over SQLite, and Apple's argument parser for the Mac tool.

A new `.swift` file needs no registration. The project and the package both take in whatever is in their folders. A file must `import` each module it uses, but never another file of its own module.

### When Xcode has to be open

Xcode must be installed, since the compiler and simulator come with it. Most work needs no more than a terminal and an editor. For completion and errors in an editor, point it at Apple's language server, `xcrun --find sourcekit-lsp`; VS Code's Swift extension does this. It understands the package well and the app's screens poorly, as those are built by the project and not by a package.

Open Xcode for:

- **The first signing on a Mac**: add the Apple account in Xcode's settings, under Accounts. After that `make dev` signs by itself. The phone also needs Developer Mode, in its Settings under Privacy & Security.
- Breakpoints in the running app, and the view and memory inspectors.
- The project's own settings, such as a new target.

### Reading the compiler

Fix the first error and build again; later ones are often its consequences.

| Message | Usual cause |
| --- | --- |
| `value of optional type 'Int?' must be unwrapped` | It may be absent. Use `??`, `if let` or `guard let`; `!` only where absence is impossible |
| `cannot find 'X' in scope` | A missing `import`, or X is not `public` in its module |
| `switch must be exhaustive` | A case is not handled. Add it, not a `default` |
| `'self' is immutable` | The function changes its struct: mark it `mutating` |
| `main actor-isolated property 'n' can not be mutated from a nonisolated context` | Code off the main actor touches screen state. Mark the function `@MainActor`, or hand over a value |
| `'async' call in a function that does not support concurrency` | Make the caller `async`, or start a `Task` |
| `… was never used` | A warning, and so an error here. Remove it, or assign to `_` |

If a test cannot find a resource file just added to `Package.swift`, and a fresh checkout can, the old build is being reused: delete the package's `.build/`.

## One change by hand

Records shows a long activity as `Walk 90 min`. This change makes it `Walk 1 h 30 min`. It is an exercise: every step was carried out as written, and the app does not have it. The same path fits most small changes.

Run everything from the repository root. No models are needed.

### 1. Make a branch

```sh
git switch -c activity-hours integration
```

### 2. Find the code

Search for what is on the screen. The number is a value, so search for the fixed part:

```sh
grep -rn 'min"' --include='*.swift' Packages/MedataKit/Sources Medata
```

Two of the six lines build an activity's text, and both are in `Packages/MedataKit/Sources/Records/EventText.swift`: the row in Records, and the save button. Then see who uses them, and which tests know the wording:

```sh
grep -rn 'EventText.valueLine\|EventText.saveLabel' --include='*.swift' Medata
grep -rnE '(Walk|Swim) [0-9]+ min' --include='*.swift' Packages/MedataKit/Tests MedataTests MedataUITests
```

The tests use 45 minutes, which this change leaves alone. Read the notes too: [CODEBASE.md](CODEBASE.md#to-change-something) gives [records-timeline.md](agent-notes/records-timeline.md) for the Records list.

### 3. Change the spec

The spec decides, so it goes first. `grep -rn 'Walk 45 min' specs` finds both places.

In `specs/records/requirements.md`, the table under requirement 9.9:

```markdown
| Activity | The kind and, where recorded, the duration, `Walk 45 min`, in hours from an hour up, `Walk 1 h 30 min` |
```

In `specs/records/design.md`, the save labels:

```markdown
| Activity of the last kind | `Save Walk`, `Save Walk 45 min`, `Save Walk 1 h 30 min` | 1 | The kind opens selected (7.2) and duration is optional |
```

At the end of `specs/records/tasks.md`, a task, which is a line of Markdown with the next free number:

```markdown
- [ ] 15. Show an activity of an hour or more in hours and minutes
  - Requirements: [9.1](requirements.md#9.1)
```

### 4. Write the test, and see it fail

In `Packages/MedataKit/Tests/RecordsTests/EventTextTests.swift`, the test `eachTypeHasItsValueLine` has a table of cases. After the `Walk 45 min` row add:

```swift
            (draft(.activity, value: 59, kind: "walk", mark: "manual"), "Walk 59 min", nil),
            (draft(.activity, value: 60, kind: "walk", mark: "manual"), "Walk 1 h", nil),
            (draft(.activity, value: 90, kind: "walk", mark: "manual"), "Walk 1 h 30 min", nil),
```

After that test's closing brace, add one for the button:

```swift
    @Test func theSaveLabelGivesALongActivityInHours() {
        #expect(EventText.saveLabel(draft(.activity, value: 90, kind: "walk", mark: "manual")) == "Save Walk 1 h 30 min")
    }
```

`@Test` marks a test and `#expect` is an `assert` that prints both sides. `draft` is a helper of these tests. Run this file's tests alone:

```sh
swift test --package-path Packages/MedataKit --filter EventTextTests
```

The first build takes about half a minute, later ones a few seconds. It should fail, and say why:

```text
✘ Test eachTypeHasItsValueLine() recorded an issue at EventTextTests.swift:38:13: Expectation failed: …
↳   EventText.valueLine(event) → ValueLine(value: "Walk 90 min", note: nil)
↳   EventText.ValueLine(value: value, note: note) → ValueLine(value: "Walk 1 h 30 min", note: nil)
```

### 5. Write the code

In `EventText.swift`, add this above `/// A dose's units`:

```swift
    /// An activity's duration, from its minutes: `45 min`, `1 h`, `1 h 30 min`.
    private static func duration(_ minutes: Double) -> String {
        let (hours, rest) = Int(minutes).quotientAndRemainder(dividingBy: 60)
        if hours == 0 { return "\(rest) min" }
        return rest == 0 ? "\(hours) h" : "\(hours) h \(rest) min"
    }
```

Use it in both places. In `saveLabel`, under `case .activity`:

```swift
            return draft.value.map { "Save \(kind) \(duration($0))" } ?? "Save \(kind)"
```

In `valueLine`, under `case .activity`:

```swift
            return ValueLine(value: event.value.map { "\(kind) \(duration($0))" } ?? kind, note: nil)
```

`value` is a `Double?` because the duration need not be recorded. `map` and `??` keep that case: a walk with no duration is still `Walk`.

### 6. See it pass

```sh
swift test --package-path Packages/MedataKit --filter EventTextTests
swift test --package-path Packages/MedataKit
make lint
```

The first ends `✔ Test run with 7 tests in 1 suite passed`. The second runs every module's tests in about half a minute, and prints one such line for each module. It also prints `Executed 0 tests` for each: that is the older test framework, which the package does not use. Trust the exit code, `echo $?`, which is 0 when all passed.

### 7. Run the app's tests

Tests of the app itself need a simulator. `make test` and `make test-ui` run all of them ([QUICKSTART.md](QUICKSTART.md#run-the-tests)). For a few, define this in your shell:

```sh
SIM="iPhone 18 Pro"    # a name from: xcrun simctl list devices available
apptest() {
  xcodebuild -quiet -project Medata.xcodeproj -scheme Medata -configuration Debug \
    -derivedDataPath .build/DerivedData -destination "platform=iOS Simulator,name=$SIM,OS=latest" \
    'SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) MODEL_STUB' test "$@"
}
apptest -only-testing:MedataTests/EntryFormTests \
        -only-testing:MedataUITests/RecordsTests/testEachTypeShowsItsValueLineAndItsDateAndTime
echo $?
```

The form is `<target>/<class or struct>/<test>`. `MODEL_STUB` builds with stand-ins for the trained models. The first test checks the entry form; the second opens the app and reads the rows as a user would, tapping by itself. `-quiet` hides which tests passed, so read the result:

```sh
xcrun xcresulttool get test-results summary \
  --path "$(ls -td .build/DerivedData/Logs/Test/*.xcresult | head -1)" | grep -E '"(result|passedTests|failedTests)"'
```

Notes, warnings that a model `is not the … Config/bundled.json describes`, and lines with `debugger version lookup failed` are normal here.

### 8. Look at it

Build, start the simulator, install and launch:

```sh
make debug-stub
xcrun simctl boot "$SIM"    # an error that it is already Booted is fine
open -a DeviceHub              # the window that shows it
xcrun simctl install "$SIM" .build/DerivedData/Build/Products/Debug-iphonesimulator/Medata.app
SIMCTL_CHILD_MEDATA_SEED=timeline SIMCTL_CHILD_MEDATA_DIRECTORY=/tmp/medata-try \
  xcrun simctl launch --terminate-running-process "$SIM" rtob.MeData
```

`simctl` passes on each variable that starts with `SIMCTL_CHILD_`, without that prefix. `MEDATA_SEED=timeline` fills an empty database with one record of each kind, and `MEDATA_DIRECTORY` keeps this trial out of the app's usual data. Both work only in a Debug build.

Device Hub came with Xcode 27, in place of an app named Simulator. Choose the simulator in its list; a click on its screen is a tap.

In the simulator, on Home tap **Activity**, tap **Duration**, type 90. The button reads `Save Walk 1 h 30 min`. Tap it, then the **Records** tab: the new row is at the top, and the seeded `Walk 45 min` further down. `xcrun simctl io "$SIM" screenshot walk.png` takes a picture.

What the app wrote is an ordinary SQLite file, which holds minutes, unchanged by how they are shown:

```sh
sqlite3 /tmp/medata-try/medata.sqlite "SELECT type, kind, value FROM event WHERE type = 'activity'"
```

If something is wrong, the app's log is the place to look. Start this before the launch; it never holds a glucose, insulin or carbohydrate value:

```sh
xcrun simctl spawn "$SIM" log stream --level info --style compact --predicate 'subsystem == "rtob.MeData"'
```

### 9. Commit

Tick the task (`- [x] 15.`). If the notes describe what you changed, change them too. Then:

```sh
git diff
git add -A
git commit -m "[<initials>]: activities of an hour or more show in hours" -m "Records 9.1, task 15."
```

The commit form is in [AGENTS.md](../AGENTS.md). A change meant to stay also has a row in the run book and a tag before it starts, and is merged when done: [Working by hand](RUNBOOK.md#working-by-hand). How it gets from there to the phone is in [RELEASE.md](RELEASE.md).

To drop the exercise instead:

```sh
git switch integration
git branch -D activity-hours
rm -r /tmp/medata-try
```

## Where the next change starts

| Kind of change | Where, and how to test it |
| --- | --- |
| Wording, colours, defaults | [UI_CONFIGURATION.md](UI_CONFIGURATION.md) |
| A rule or a calculation | The package; test it with `swift test`, as above |
| A screen | `Medata/Pages/<Page>/`; its model in `MedataTests`, its taps in `MedataUITests` |
| What is stored | Read [Where data lives](CODEBASE.md#where-data-lives) first: a changed table erases the records on every device that gets the build |
| A new screen | [Below](#a-new-screen) |
| A new module or dependency | `Package.swift`, after the table in the [platform design](../specs/platform/design.md#package-modules) |

### A new screen

1. **Spec.** Add the page to the [page inventory](../specs/platform/design.md#page-inventory), and what it does to the spec that owns it.
2. **Page.** Add a folder for it in `Medata/Pages/`, inside its parent's when it is reached from one page only. The view is a struct that conforms to `View`; its decisions go in a model beside it.
3. **Way in.** This depends on the kind of page:

   | Kind | Change |
   | --- | --- |
   | A page in Settings | In `Medata/Pages/Settings/SettingsPage.swift`, a case of `Row`, its `title` and its `page`. The compiler asks for the last two |
   | A sheet or a pushed page | The page that opens it: a `.sheet` or a `NavigationLink`. A sheet opened from several places, a link or a launcher goes through `AppRouter` ([navigation](agent-notes/platform-navigation.md)) |
   | A tab | `AppTab` in `Navigation/Destination.swift`, and a `Tab` in `Medata/App/RootTabs.swift` |

4. **Tests.** The model's in `MedataTests`, the taps in `MedataUITests`. A row in Settings also goes in the list at the top of `SettingsTests.swift`, a tab in `ShellTests.swift`.

Apple's own book, [The Swift Programming Language](https://docs.swift.org/swift-book/), is the reference for the rest.
