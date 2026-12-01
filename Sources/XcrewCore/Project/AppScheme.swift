/// The scheme that launches the project's app, for what Claude reads beside the Xcode MCP's runs, which run Xcode's
/// active scheme and take none of their own (docs/findings.md, *Xcode's scheme for the Xcode MCP's runs*).
struct AppScheme: Sendable {
    /// The config's `app` profile's scheme.
    let name: String
    /// Whether a regenerate resets Xcode's selection: Tuist's does, the only generator it's recorded for.
    let resetsOnRegenerate: Bool

    /// The config's `app` profile's scheme; nil without one, as the project's own schemes aren't read for it. Read while
    /// an Xcode tool is in use, so its generator is looked for below the root in any folder.
    static func of(_ project: Project) -> AppScheme? {
        of(project, layout: project.layout(.anywhereButHome))
    }

    /// As `of(_:)`, with the generator read from the caller's `layout`, walked as far as its reach allows.
    static func of(_ project: Project, layout: ProjectLayout) -> AppScheme? {
        project.scheme(ofProfile: "app").map { AppScheme(name: $0, resetsOnRegenerate: layout.generator?.generator == .tuist) }
    }

    /// What the session starts with: what `RunProject` runs, how to change it, and the app's scheme.
    var briefingNote: String {
        "The Xcode MCP's `RunProject` builds and runs Xcode's active scheme and takes no scheme of its own; `XcodeSwitchScheme` selects one in the person's open Xcode and keeps the run destination. `\(name)` launches the app." + reset
    }

    /// What a run that built and launched nothing adds: why that can be, and the app's scheme.
    var failedLaunchNote: String {
        "xcrew: `RunProject` built Xcode's active scheme and launched nothing from it, which happens when that scheme has no app to launch, and also when the app fails at launch. `\(name)` launches the app. `XcodeSwitchScheme` selects a scheme in the person's open Xcode and keeps the run destination." + reset
    }

    private var reset: String {
        resetsOnRegenerate ? " A regenerate resets Xcode's selection to the first scheme in alphabetical order." : ""
    }
}
