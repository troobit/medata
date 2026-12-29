import ArgumentParser
import Estimation
import Foundation
import PhoneRun

/// `medata phone-run`: runs one model file on the phone, in the phone runner, on one capture (18).
struct PhoneRunCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "phone-run", abstract: "Runs a model on the phone, without a build, and compares its output with the Mac's.",
        usage: """
            medata phone-run --model <model> --as <role> --capture <attempt> [--units <units>] [--mac-units <units>] [--repeat <n>] [--limit <seconds>]
            medata phone-run --clear
            """,
        discussion: "`make phone-runner` puts the runner on the phone."
    )

    @Option(help: "The model, as an .mlpackage or an .mlmodelc.")
    var model: URL?

    @Option(name: .customLong("as"), help: "What the app runs it as: segmenter, reconstruction or depth-completion.")
    var role: ModelRole?

    @Option(help: "The attempt whose top-down photo and depth it is run on.")
    var capture: UUID?

    @Option(help: "The compute units on the phone; app is what the app gives the model.")
    var units = Units.app

    @Option(help: "The compute units on the Mac.")
    var macUnits = Units.cpu

    @Option(name: .customLong("repeat"), help: "The number of predictions.")
    var predictions = 1

    @Option(help: "The seconds the whole run may take.")
    var limit = 600

    @Flag(help: "Removes every model and every run from the runner.")
    var clear = false

    @Option(help: "The phone, as `xcrun devicectl list devices` shows it. $DEVICE sets the default, as for `make dev`.")
    var device = ProcessInfo.processInfo.environment["DEVICE"] ?? "you"

    @OptionGroup var shared: SharedOptions

    func validate() throws {
        guard clear || (model != nil && role != nil && capture != nil) else { throw ValidationError("Give --model, --as and --capture, or --clear.") }
        guard predictions > 0, limit > 0 else { throw ValidationError("--repeat and --limit are 1 or more.") }
    }

    func run() async throws {
        let phone = Devicectl(device: device, app: PhoneRunner.app)
        guard !clear, let model, let role, let capture else {
            try phone.checkUnlocked()
            return try phone.launch(["--clear"], timeout: 60)
        }
        let runner = try PhoneRunner(corpus: Corpus(shared.corpus), phone: phone)
        let outcome = try await runner.run(
            model, as: role, on: capture, units: units, macUnits: macUnits, predictions: predictions, limit: limit
        )
        try shared.publish(outcome.report)
        if let failure = outcome.failure { throw Refusal(failure) }
    }
}

extension ModelRole: @retroactive ExpressibleByArgument {
    public init?(argument: String) {
        self.init(rawValue: argument.replacing("-", with: "_"))
    }
}
