//
//  JournalView.swift
//  Mapsake
//
//  Native, cache-friendly reader for the Mapsake Journal API.
//

import SwiftUI

struct JournalView: View {
    @State private var posts: [JournalPostSummary] = []
    @State private var loading = true
    @State private var error: Error?

    var body: some View {
        Group {
            if loading && posts.isEmpty {
                ProgressView("Loading the Journal")
            } else if posts.isEmpty, error != nil {
                ContentUnavailableView {
                    Label("Journal unavailable", systemImage: "wifi.exclamationmark")
                } description: {
                    Text("Check your connection and try again. Previously opened links remain available on mapsake.app.")
                } actions: {
                    Button("Try Again") { Task { await load() } }
                    Link("Open mapsake.app", destination: URL(string: "https://mapsake.app/blog")!)
                }
            } else {
                List(posts) { post in
                    NavigationLink {
                        JournalPostView(summary: post)
                    } label: {
                        VStack(alignment: .leading, spacing: 7) {
                            if let hero = post.heroImageURL, hero.isHTTPS {
                                HTTPSImage(url: hero) { image in
                                    image.resizable().scaledToFill()
                                } placeholder: {
                                    Rectangle().fill(Color.secondary.opacity(0.12))
                                        .overlay { ProgressView() }
                                }
                                .frame(height: 150)
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                            Text(post.title).font(.title3.bold()).lineLimit(3)
                            Text(JournalPreviewPolicy.preview(post.summary))
                                .font(.callout).foregroundStyle(.secondary)
                                .lineLimit(3, reservesSpace: false)
                            HStack {
                                Text(post.publishedAt, style: .date)
                                Text("·")
                                Text("\(post.readingMinutes) min read")
                            }
                            .font(.caption).foregroundStyle(.tertiary)
                        }
                        .padding(.vertical, 5)
                    }
                }
                .refreshable { await load() }
            }
        }
        .navigationTitle("Mapsake Journal")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .accessibilityIdentifier("journal.list")
    }

    private func load() async {
        loading = true
        do {
            posts = try await JournalService.shared.list()
            error = nil
        } catch {
            self.error = error
        }
        loading = false
    }
}

private struct JournalPostView: View {
    let summary: JournalPostSummary
    @State private var post: JournalPost?
    @State private var loading = true
    @State private var failed = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let hero = (post?.heroImageURL ?? summary.heroImageURL), hero.isHTTPS {
                    HTTPSImage(url: hero) { image in
                        image.resizable().scaledToFill()
                    } placeholder: {
                        Rectangle().fill(Color.secondary.opacity(0.12)).overlay { ProgressView() }
                    }
                    .frame(maxWidth: .infinity).frame(height: 220)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
                Text(summary.title).font(.largeTitle.bold())
                Text(summary.summary).font(.title3).foregroundStyle(.secondary)
                HStack {
                    Text(summary.publishedAt, style: .date)
                    Text("·")
                    Text("\(summary.readingMinutes) min read")
                }
                .font(.subheadline).foregroundStyle(.secondary)
                Divider()
                if let post {
                    JournalArticleBody(markdown: post.bodyMarkdown)
                } else if loading {
                    HStack { Spacer(); ProgressView("Loading article"); Spacer() }
                } else if failed {
                    ContentUnavailableView {
                        Label("Article unavailable", systemImage: "wifi.exclamationmark")
                    } actions: {
                        Button("Try Again") { Task { await load() } }
                        Link("Read on mapsake.app", destination: summary.url)
                    }
                }
                Link("Open this article in your browser", destination: summary.url)
                    .font(.subheadline.weight(.semibold))
            }
            .frame(maxWidth: 760, alignment: .leading)
            .padding()
            .frame(maxWidth: .infinity)
        }
        .environment(\.openURL, OpenURLAction { $0.isHTTPS ? .systemAction : .discarded })
        .navigationTitle("Journal")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .accessibilityIdentifier("journal.post")
    }

    private func load() async {
        loading = true
        failed = false
        do {
            post = try await JournalService.shared.post(slug: summary.slug)
        } catch {
            failed = true
        }
        loading = false
    }

}

enum JournalPreviewPolicy {
    static func preview(_ summary: String, maximumCharacters: Int = 180) -> String {
        let normalized = summary.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        guard normalized.count > maximumCharacters else { return normalized }
        let prefix = normalized.prefix(maximumCharacters)
        let boundary = prefix.lastIndex(of: " ") ?? prefix.endIndex
        return String(prefix[..<boundary]) + "…"
    }
}

enum JournalMarkdownBlock: Equatable, Sendable {
    case heading(level: Int, text: String)
    case paragraph(String)
    case unorderedList([String])
    case orderedList([String])
    case quote(String)
    case image(alt: String, url: URL)
    case code(String)
    case divider
}

enum JournalMarkdownParser {
    private static let siteURL = URL(string: "https://mapsake.app")!

    static func parse(_ source: String) -> [JournalMarkdownBlock] {
        Log.measure("JournalMarkdownParse") {
            let lines = source.replacingOccurrences(of: "\r\n", with: "\n")
                .components(separatedBy: "\n")
            var blocks: [JournalMarkdownBlock] = []
            var index = 0
            while index < lines.count {
                let line = lines[index].trimmingCharacters(in: .whitespaces)
                if line.isEmpty { index += 1; continue }
                if line.hasPrefix("```") {
                    index += 1
                    var code: [String] = []
                    while index < lines.count,
                          !lines[index].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                        code.append(lines[index]); index += 1
                    }
                    if index < lines.count { index += 1 }
                    blocks.append(.code(code.joined(separator: "\n")))
                    continue
                }
                if line == "---" || line == "***" {
                    blocks.append(.divider); index += 1; continue
                }
                if let image = imageBlock(line) {
                    blocks.append(image); index += 1; continue
                }
                let headingPrefix = line.prefix { $0 == "#" }
                if !headingPrefix.isEmpty, headingPrefix.count <= 6,
                   line.dropFirst(headingPrefix.count).first == " " {
                    blocks.append(.heading(
                        level: headingPrefix.count,
                        text: String(line.dropFirst(headingPrefix.count + 1))))
                    index += 1; continue
                }
                if isUnordered(line) {
                    var items: [String] = []
                    while index < lines.count {
                        let item = lines[index].trimmingCharacters(in: .whitespaces)
                        guard isUnordered(item) else { break }
                        items.append(String(item.dropFirst(2))); index += 1
                    }
                    blocks.append(.unorderedList(items)); continue
                }
                if let item = orderedItem(line) {
                    var items = [item]
                    index += 1
                    while index < lines.count,
                          let next = orderedItem(lines[index].trimmingCharacters(in: .whitespaces)) {
                        items.append(next); index += 1
                    }
                    blocks.append(.orderedList(items)); continue
                }
                if line.hasPrefix("> ") {
                    var quote = [String(line.dropFirst(2))]
                    index += 1
                    while index < lines.count {
                        let next = lines[index].trimmingCharacters(in: .whitespaces)
                        guard next.hasPrefix("> ") else { break }
                        quote.append(String(next.dropFirst(2))); index += 1
                    }
                    blocks.append(.quote(quote.joined(separator: " "))); continue
                }

                var paragraph = [line]
                index += 1
                while index < lines.count {
                    let next = lines[index].trimmingCharacters(in: .whitespaces)
                    guard !next.isEmpty, !startsBlock(next) else { break }
                    paragraph.append(next); index += 1
                }
                blocks.append(.paragraph(paragraph.joined(separator: " ")))
            }
            return blocks
        }
    }

    private static func isUnordered(_ line: String) -> Bool {
        line.hasPrefix("- ") || line.hasPrefix("* ")
    }

    private static func orderedItem(_ line: String) -> String? {
        guard let period = line.firstIndex(of: "."), period != line.startIndex else { return nil }
        guard line[..<period].allSatisfy(\.isNumber) else { return nil }
        let after = line.index(after: period)
        guard after < line.endIndex, line[after] == " " else { return nil }
        return String(line[line.index(after: after)...])
    }

    private static func imageBlock(_ line: String) -> JournalMarkdownBlock? {
        guard line.hasPrefix("!["), let middle = line.range(of: "]("), line.hasSuffix(")") else {
            return nil
        }
        let alt = String(line[line.index(line.startIndex, offsetBy: 2)..<middle.lowerBound])
        let rawURL = String(line[middle.upperBound..<line.index(before: line.endIndex)])
        guard let url = URL(string: rawURL, relativeTo: siteURL)?.absoluteURL, url.isHTTPS else { return nil }
        return .image(alt: alt, url: url)
    }

    private static func startsBlock(_ line: String) -> Bool {
        line.hasPrefix("#") || line.hasPrefix("```") || line.hasPrefix("> ")
            || isUnordered(line) || orderedItem(line) != nil || imageBlock(line) != nil
            || line == "---" || line == "***"
    }
}

private struct JournalArticleBody: View {
    let blocks: [JournalMarkdownBlock]

    init(markdown: String) {
        blocks = JournalMarkdownParser.parse(markdown)
    }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 18) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                blockView(block)
            }
        }
        .textSelection(.enabled)
        .accessibilityIdentifier("journal.article.blocks")
    }

    @ViewBuilder
    private func blockView(_ block: JournalMarkdownBlock) -> some View {
        switch block {
        case let .heading(level, text):
            inlineText(text)
                .font(level <= 2 ? .title2.bold() : .headline)
                .padding(.top, 8)
        case let .paragraph(text):
            inlineText(text).font(.body).lineSpacing(5)
        case let .unorderedList(items):
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(verbatim: "•").fontWeight(.bold)
                        inlineText(item).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .padding(.leading, 6)
        case let .orderedList(items):
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(items.enumerated()), id: \.offset) { number, item in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(verbatim: "\(number + 1).")
                            .fontWeight(.semibold).monospacedDigit()
                        inlineText(item).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .padding(.leading, 6)
        case let .quote(text):
            HStack(alignment: .top, spacing: 12) {
                RoundedRectangle(cornerRadius: 2).fill(.secondary).frame(width: 4)
                inlineText(text).italic().foregroundStyle(.secondary)
            }
        case let .image(alt, url):
            VStack(alignment: .leading, spacing: 7) {
                HTTPSImage(url: url) { image in
                    image.resizable().scaledToFit()
                } placeholder: {
                    RoundedRectangle(cornerRadius: 16).fill(Color.secondary.opacity(0.12))
                        .aspectRatio(16 / 10, contentMode: .fit).overlay { ProgressView() }
                }
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .accessibilityLabel(Text(alt))
                if !alt.isEmpty {
                    Text(alt).font(.caption).foregroundStyle(.secondary)
                }
            }
        case let .code(text):
            ScrollView(.horizontal) {
                Text(verbatim: text).font(.system(.callout, design: .monospaced))
                    .padding(14)
            }
            .background(Color.secondary.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
        case .divider:
            Divider()
        }
    }

    private func inlineText(_ source: String) -> Text {
        let absoluteLinks = source.replacingOccurrences(
            of: "](/", with: "](https://mapsake.app/")
        let attributed = (try? AttributedString(
            markdown: absoluteLinks,
            options: .init(interpretedSyntax: .full))) ?? AttributedString(source)
        return Text(attributed)
    }
}
