import SwiftUI

/// What the settings ask about sending the results of scans.
struct ScanResultsPrompt {
    var send = false, delete = false, failed = false
    /// The offer to delete comes from the switch, and not from the button.
    var turnedOff = false
}

/// The switch, how many results the server has and the way to delete them.
struct ScanResultsRows: View {
    let results: ScanResults
    @Binding var prompt: ScanResultsPrompt

    var body: some View {
        // On while it is asked, so that the switch goes back when the answer is no.
        Toggle("Send scan results", isOn: Binding(get: { results.isOn || prompt.send }, set: { on in
            if on {
                prompt.send = true
            } else {
                results.say(false)
                if results.state.count > 0 { (prompt.delete, prompt.turnedOff) = (true, true) }
            }
        }))
        if results.isOn || results.state.count > 0 {
            LabeledContent("Results sent") {
                if results.deleting {
                    ProgressView().accessibilityLabel("Deleting")
                } else {
                    Text(verbatim: results.state.count.formatted())
                }
            }
        }
        if results.state.count > 0 {
            Button("Delete sent results", role: .destructive) { (prompt.delete, prompt.turnedOff) = (true, false) }
                .foregroundStyle(results.deleting ? Color(.tertiaryLabel) : .red)
                .disabled(results.deleting)
        }
    }
}

/// The alerts of `ScanResultsRows`, which belong to the whole list: a row can be taken away while it is asked.
struct ScanResultsAlerts: ViewModifier {
    let results: ScanResults
    @Binding var prompt: ScanResultsPrompt

    func body(content: Content) -> some View {
        content
            .alert(ScanResultsQuestion.title, isPresented: $prompt.send) {
                Button("Yes") { results.say(true) }
                Button("No thanks", role: .cancel) {}
            } message: {
                ScanResultsQuestion.text
            }
            .alert("Delete the results that were sent?", isPresented: $prompt.delete) {
                Button("Delete", role: .destructive) {
                    Task { if await !results.deleteAll() { prompt.failed = true } }
                }
                if prompt.turnedOff {
                    Button("Keep", role: .cancel) {}
                } else {
                    Button("Cancel", role: .cancel) {}
                }
            } message: {
                Text("They are deleted from the server, also those from your other devices.")
            }
            .alert("The results couldn't be deleted", isPresented: $prompt.failed) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("The server doesn't answer. Try again later.")
            }
    }
}
