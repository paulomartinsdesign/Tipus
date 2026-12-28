import Foundation

/// Outline operations for scripts. Python runs in its own process, so the
/// `TipusApp` module sends a layer (as JSON) to the running executable
/// started with `--script-helper <operation>` and reads the edited layer back.
/// The app and the self-test call `runIfRequested()` first thing in `main`.
public enum ScriptHelper {
    public static let flag = "--script-helper"

    public enum Failure: Error, LocalizedError {
        case unknownOperation(String)
        case needsMacOS14(String)

        public var errorDescription: String? {
            switch self {
            case .unknownOperation(let op): return "Operação desconhecida: \(op)"
            case .needsMacOS14(let op): return "\(op) precisa do macOS 14 ou mais recente."
            }
        }
    }

    /// The layer after `operation`. Paths only; components are left as they are.
    public static func apply(_ operation: String, to layer: Layer) throws -> Layer {
        var layer = layer
        switch operation {
        case "removeOverlap":
            guard #available(macOS 14, *) else { throw Failure.needsMacOS14(operation) }
            layer.removeOverlap()
        case "correctPathDirection":
            layer.correctPathDirections()
        case "addNodesAtExtremes":
            layer.paths = layer.paths.map { $0.addingExtremes() }
        case "cleanUpPaths":
            layer.paths = layer.paths.map { $0.tidied() }.filter { $0.nodes.count > 1 }
        case "eraseOpenCorners":
            layer.eraseOpenCorners()
        default:
            throw Failure.unknownOperation(operation)
        }
        return layer
    }

    /// Handles a helper call and exits; returns at once when the process was
    /// not started as a helper.
    public static func runIfRequested(arguments: [String] = CommandLine.arguments) {
        guard arguments.count >= 3, arguments[1] == flag else { return }
        let input = FileHandle.standardInput.readDataToEndOfFile()
        do {
            let layer = try JSONDecoder().decode(Layer.self, from: input)
            let result = try apply(arguments[2], to: layer)
            FileHandle.standardOutput.write(try JSONEncoder().encode(result))
            exit(0)
        } catch {
            FileHandle.standardError.write(Data(error.localizedDescription.utf8))
            exit(1)
        }
    }
}
