import CoreAudioKit
import ShowKit
import SwiftUI

/// Picks the MIDI device a console is reached through, and pairs Bluetooth
/// MIDI adapters (iOS Settings can't pair them; this is Apple's own screen).
struct MIDIDevicePicker: View {
    @Binding var device: String
    @State private var names: [String] = []
    @State private var pairing = false

    var body: some View {
        Picker("MIDI device", selection: $device) {
            Text("Choose…").tag("")
            ForEach(choices, id: \.self) { name in
                if names.contains(name) {
                    Text(name).tag(name)
                } else {
                    Text("\(name) (not connected)").tag(name)
                }
            }
        }
        .onAppear(perform: refresh)
        Button("Pair Bluetooth MIDI…", systemImage: "dot.radiowaves.left.and.right") { pairing = true }
            .sheet(isPresented: $pairing, onDismiss: refresh) {
                BluetoothMIDIPairing { pairing = false }
                    .ignoresSafeArea()
            }
        Button("Look again", systemImage: "arrow.clockwise", action: refresh)
        if names.isEmpty {
            Text("No MIDI devices yet. Switch the adapter on and pair it, or plug in a USB MIDI interface.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    /// The devices iOS sees, plus the saved one if it's switched off right now.
    private var choices: [String] {
        device.isEmpty || names.contains(device) ? names : names + [device]
    }

    private func refresh() {
        names = MIDIDevices.destinationNames()
        // First time: pick the only device there is.
        if device.isEmpty, names.count == 1 { device = names[0] }
    }
}

/// Apple's Bluetooth MIDI pairing screen (lists nearby adapters; tap Connect).
struct BluetoothMIDIPairing: UIViewControllerRepresentable {
    let done: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(done: done) }

    func makeUIViewController(context: Context) -> UINavigationController {
        let central = CABTMIDICentralViewController()
        central.navigationItem.title = "Bluetooth MIDI"
        central.navigationItem.rightBarButtonItem = UIBarButtonItem(
            barButtonSystemItem: .done, target: context.coordinator, action: #selector(Coordinator.finish)
        )
        return UINavigationController(rootViewController: central)
    }

    func updateUIViewController(_ controller: UINavigationController, context: Context) {}

    final class Coordinator: NSObject {
        let done: () -> Void

        init(done: @escaping () -> Void) {
            self.done = done
        }

        @objc func finish() { done() }
    }
}
