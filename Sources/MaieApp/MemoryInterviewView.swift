import MaieCore
import SwiftUI

private final class InterviewFields: ObservableObject {
    @Published var answers: [String]
    @Published var error = ""

    init(_ interview: MemoryInterview) {
        answers = Array(repeating: "", count: interview.questions.count)
    }
}

struct MemoryInterviewView: View {
    let interview: MemoryInterview
    @Binding var draft: String
    @StateObject private var fields: InterviewFields
    @Environment(\.dismiss) private var dismiss

    init(_ interview: MemoryInterview, draft: Binding<String>) {
        self.interview = interview
        self._draft = draft
        _fields = StateObject(wrappedValue: InterviewFields(interview))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(interview == .personal ? "How you think" : "About this project")
                .font(.system(size: 21, design: .serif))
            Text("Skip any question. Review your answers in the editor before saving. Nothing is sent.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(interview.questions.indices, id: \.self) { i in
                        VStack(alignment: .leading, spacing: 5) {
                            Text(interview.questions[i]).fontWeight(.medium)
                            TextField("Optional", text: $fields.answers[i], axis: .vertical)
                                .lineLimit(1...4).textFieldStyle(.roundedBorder)
                                .accessibilityLabel(interview.questions[i])
                        }
                    }
                }
            }
            if !fields.error.isEmpty { Text(fields.error).foregroundStyle(.orange) }
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Review answers") {
                    do {
                        draft = try interview.draft(answers: fields.answers, addingTo: draft)
                        dismiss()
                    } catch { fields.error = error.localizedDescription }
                }.buttonStyle(.borderedProminent)
            }
        }.font(.system(size: MaieType.text)).padding(18).frame(width: 380, height: 440)
    }
}
