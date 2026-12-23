import Foundation
import Testing
@testable import Glance

/// The links to GitHub's forms: only versions in them, and matching the forms in the repository.
struct FeedbackTests {
    private let system = OperatingSystemVersion(majorVersion: 27, minorVersion: 2, patchVersion: 0)

    @Test func linksCarryOnlyTheVersions() {
        #expect(Feedback.problem.url(version: "0.5", build: 43, system: system).absoluteString
            == "https://github.com/JaviGoni/glance/issues/new?template=bug.yml&version=0.5%20(43)&system=macOS%2027.2")
        #expect(Feedback.idea.url(version: "0.5", build: 43, system: system).absoluteString
            == "https://github.com/JaviGoni/glance/issues/new?template=idea.yml&version=0.5%20(43)")
    }

    /// A renamed form or field would open an empty form without any error.
    @Test(arguments: [Feedback.problem, .idea])
    func formsHaveTheLinkedFields(feedback: Feedback) throws {
        let items = try #require(URLComponents(url: feedback.url(version: "1", build: 1, system: system), resolvingAgainstBaseURL: false)?.queryItems)
        let template = try #require(items.first { $0.name == "template" }?.value)
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let form = try String(contentsOf: root.appendingPathComponent(".github/ISSUE_TEMPLATE/\(template)"), encoding: .utf8)
        for item in items where item.name != "template" {
            #expect(form.contains("id: \(item.name)\n"))
        }
    }
}
