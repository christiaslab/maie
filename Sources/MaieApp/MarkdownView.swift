import AppKit
import MaieCore
import SwiftUI

/// Renders static native SwiftUI blocks from model Markdown.
/// Never uses WebView; all inline links are stripped so replies stay inert data.
struct MarkdownView: View {
    let source: String
    var proposedPrompt: String?
    var fontSize: CGFloat = MaieType.body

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
                let prompt = language == "prompt"
                HStack {
                    Text(prompt ? "Proposed prompt" : language ?? "code")
                        .font(.system(size: MaieType.caption, weight: .medium)).foregroundStyle(.secondary)
                    Spacer()
                    if !prompt || proposedPrompt == code.trimmingCharacters(in: .whitespacesAndNewlines) {
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(prompt ? proposedPrompt ?? "" : code, forType: .string)
                        } label: {
                            Label(prompt ? "Copy prompt" : "Copy", systemImage: "doc.on.doc")
                                .font(.system(size: MaieType.caption))
                        }
                        .buttonStyle(.plain).foregroundStyle(.secondary)
                    }
                }
                if prompt {
                    Text(verbatim: code).font(.system(size: fontSize)).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        Text(code)
                            .font(.system(size: max(11, fontSize - 1), design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .padding(9)
            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.08), lineWidth: 1))
        case .table(let headers, let rows):
            // Cells wrap inside the reading column instead of truncating in a horizontal scroller.
            Grid(alignment: .topLeading, horizontalSpacing: 0, verticalSpacing: 0) {
                GridRow {
                    ForEach(Array(headers.enumerated()), id: \.offset) { _, header in
                        tableCell(header, bold: true)
                            .background(Color.primary.opacity(0.06))
                    }
                }
                Divider().gridCellUnsizedAxes(.horizontal)
                ForEach(Array(rows.enumerated()), id: \.offset) { rowIndex, row in
                    GridRow {
                        ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                            tableCell(cell, bold: false)
                                .background(rowIndex % 2 == 1 ? Color.primary.opacity(0.025) : .clear)
                        }
                    }
                    if rowIndex + 1 < rows.count {
                        Divider().gridCellUnsizedAxes(.horizontal)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.1), lineWidth: 1))
        }
    }

    private func tableCell(_ source: String, bold: Bool) -> some View {
        Text(DiscussionGuidance.displayText(source))
            .font(.system(size: max(11, fontSize - 1), weight: bold ? .semibold : .regular))
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(minWidth: 60, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .textSelection(.enabled)
    }
}
