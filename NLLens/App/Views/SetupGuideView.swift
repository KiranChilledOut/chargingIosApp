import SwiftUI

/// How to translate from inside another app, easiest way first.
struct SetupGuideView: View {
    var body: some View {
        List {
            Section {
                ShareSheetSteps()
            } header: {
                Text("From the share sheet")
            } footer: {
                Text("Nothing to set up. The English opens on top of the app you are in, and closing it puts you back where you were.")
            }

            Section {
                Step(1, "In Shortcuts, make a shortcut with “Take Screenshot”.")
                Step(2, "Add “Translate Screen” from NL Lens after it.")
                Step(3, "In the Settings app, go to Accessibility › Touch › Back Tap › Double Tap and choose your shortcut.")
            } header: {
                Text("With a double tap on the back")
            } footer: {
                Text("The fastest way once it is set up. It opens NL Lens to show the result.")
            }

            Section {
                Step(1, "Make a second shortcut with “Take Screenshot” and “Explain Screen”.")
                Step(2, "Choose it for Triple Tap.")
            } header: {
                Text("An explanation, with a triple tap")
            } footer: {
                Text("For forms, where knowing what a field wants matters more than a literal translation. The answer appears over the app you are in.")
            }

            Section {
                Step(1, "Take several screenshots while you scroll.")
                Step(2, "Select them in Photos, then tap Share and Translate to English.")
            } header: {
                Text("Something longer than one screen")
            } footer: {
                Text("They are joined into one text, without the parts that overlap.")
            }
        }
        .navigationTitle("How to translate")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Shown on the start screen and in the guide, so the two always agree.
struct ShareSheetSteps: View {
    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            Step(1, "Take a screenshot and tap its preview.")
            Step(2, "Tap Share, then Translate to English.")
            Text("Not in the list the first time? Tap More or Edit Actions and add it to your favourites.")
                .font(Theme.Typeface.detail)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct Step: View {
    let number: Int
    let text: String

    init(_ number: Int, _ text: String) {
        self.number = number
        self.text = text
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.s) {
            Text("\(number).")
                .monospacedDigit()
                .foregroundStyle(.secondary)
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}
