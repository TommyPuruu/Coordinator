import AVFoundation
import Observation

/// Registra dal microfono in un file temporaneo M4A.
@MainActor @Observable
final class Recorder {
    private(set) var started: Date?
    @ObservationIgnored private var recorder: AVAudioRecorder?
    var isRecording: Bool { started != nil }

    /// Restituisce la descrizione del problema, se la registrazione non parte.
    func start() async -> String? {
        guard !isRecording else { return nil }
        guard await AVCaptureDevice.requestAccess(for: .audio) else {
            return "Coordinator non può usare il microfono. Puoi consentirlo in Impostazioni di Sistema, Privacy e sicurezza, Microfono."
        }
        let stamp = Date.now.formatted(.dateTime.day().month(.abbreviated).hour().minute().locale(Locale(identifier: "it_IT")))
        let name = "Registrazione \(stamp).m4a".replacingOccurrences(of: ":", with: ".").replacingOccurrences(of: "/", with: "-")
        let url = FileManager.default.temporaryDirectory.appending(path: name)
        do {
            let new = try AVAudioRecorder(url: url, settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 1])
            guard new.record() else { return "La registrazione non è partita. Controlla che un microfono sia collegato." }
            recorder = new
            started = .now
            return nil
        } catch { return "La registrazione non è partita: \(error.localizedDescription)" }
    }

    func stop() -> URL? {
        guard let recorder else { return nil }
        recorder.stop()
        self.recorder = nil
        started = nil
        return recorder.url
    }

    func discard() {
        if let url = stop() { try? FileManager.default.removeItem(at: url) }
    }
}
