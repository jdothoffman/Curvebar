import CoreAudio

public struct OutputDevice: Identifiable, Equatable, Sendable {
    public enum Transport: String, Codable, Sendable {
        case builtIn, usb, bluetooth, display, airPlay, virtual, aggregate, other

        init(_ raw: UInt32) {
            self = switch raw {
            case kAudioDeviceTransportTypeBuiltIn: .builtIn
            case kAudioDeviceTransportTypeUSB: .usb
            case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: .bluetooth
            case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort: .display
            case kAudioDeviceTransportTypeAirPlay: .airPlay
            case kAudioDeviceTransportTypeVirtual: .virtual
            case kAudioDeviceTransportTypeAggregate, kAudioDeviceTransportTypeAutoAggregate: .aggregate
            default: .other
            }
        }

        public var label: String {
            switch self {
            case .builtIn: "Built-in"
            case .usb: "USB"
            case .bluetooth: "Bluetooth"
            case .display: "Display"
            case .airPlay: "AirPlay"
            case .virtual: "Virtual"
            case .aggregate: "Aggregate"
            case .other: "Other"
            }
        }
    }

    public let uid: String
    public let name: String
    public let modelUID: String?
    public let transport: Transport
    public let sampleRate: Double

    public var id: String { uid }

    public init(uid: String, name: String, modelUID: String? = nil, transport: Transport, sampleRate: Double = 48_000) {
        self.uid = uid
        self.name = name
        self.modelUID = modelUID
        self.transport = transport
        self.sampleRate = sampleRate
    }

    /// The Ora by Kanto, on either connection.
    public var isOra: Bool {
        guard transport == .usb || transport == .bluetooth else { return false }
        let words = name.lowercased().split { !$0.isLetter }
        return words.contains("ora") || words.contains("kanto")
    }

    /// An aggregate can't be nested inside the private aggregate the engine builds.
    public var canProcess: Bool { transport != .aggregate }

    /// Identifies the same model on the same connection. USB UIDs contain the port when a device has no
    /// serial number, so moving the cable yields a new UID for a speaker we already know.
    var matchKey: String { [transport.rawValue, name, modelUID ?? ""].joined(separator: "|") }
}
