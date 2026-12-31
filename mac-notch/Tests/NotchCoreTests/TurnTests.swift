import Testing
@testable import NotchCore

@Test func sessionTitleFallsBackToFolder() { #expect(sessionTitle("<x>", cwd: "/a/b") == "b") }
