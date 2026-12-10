import AppKit
import MaieCore
import SwiftUI

/// Renders static native SwiftUI blocks from model Markdown.
/// Never uses WebView; all inline links are stripped so replies stay inert data.
struct MarkdownView: View {
    let source: String
    var fontSize: CGFloat = 13

    var body: some View {
        let blocks = DiscussionGuidance.blocks(source)
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                blockView(block)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func blockView(_ block: MarkdownBlock) -> some View {
        switch block {
        case .heading(let level, let text):
            Text(DiscussionGuidance.displayText(text))
                .font(.system(size: level == 1 ? fontSize + 4 : (level == 2 ? fontSize + 2 : fontSize + 1),
                              weight: .semibold, design: level == 1 ? .serif : .default))
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .padding(.top, 2)
        case .paragraph(let text):
            Text(DiscussionGuidance.displayText(text))
                .font(.system(size: fontSize))
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        case .bulletList(let items):
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .top, spacing: 7) {
                        Text("•").font(.system(size: fontSize)).foregroundStyle(.secondary)
                        Text(DiscussionGuidance.displayText(item))
                            .font(.system(size: fontSize)).lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                }
            }
        case .numberedList(let items):
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .top, spacing: 7) {
                        Text("\(item.number).").font(.system(size: fontSize).monospacedDigit()).foregroundStyle(.secondary)
                        Text(DiscussionGuidance.displayText(item.text))
                            .font(.system(size: fontSize)).lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                }
            }
        case .blockquote(let text):
            HStack(alignment: .top, spacing: 8) {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(Color.secondary.opacity(0.4))
                    .frame(width: 3)
                Text(DiscussionGuidance.displayText(text))
                    .font(.system(size: fontSize)).foregroundStyle(.secondary).lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        case .codeBlock(let language, let code):
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(language ?? "code")
                        .font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(code, forType: .string)
                    } label: {
                        Label("Copy", systemImage: "doc.on.doc")
                            .font(.system(size: 10))
                    }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    Text(code)
                        .font(.system(size: max(11, fontSize - 1), design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(9)
            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.08), lineWidth: 1))
        }
    }
}
