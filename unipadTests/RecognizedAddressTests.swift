import Foundation
import Testing

struct RecognizedAddressTests {
    private let guide = "https://unipad.io/docs/get-started?no_analytics=1"

    /// Safari's editing field draws a magnifying glass that recognition reads as a letter.
    @Test(arguments: ["Q https://unipad.io/docs/get-started?no_analytics=1",
                      "Qhttps://unipad.io/docs/get-started?no_analytics=1",
                      "O https://unipad.io/docs/get-started?no_analytics=1",
                      "https://unipad.io/docs/get-started?no_analytics=1",
                      "https:// unipad.io/docs/get-started? no_analytics=1"])
    func startsAtTheScheme(line: String) {
        #expect(RecognizedAddress.address(in: line, host: "unipad.io") == guide)
    }

    @Test(arguments: ["unipad.io/docs/get-started?no_analytics=1",
                      "Q unipad.io/docs/get-started?no_analytics=1",
                      "Q unipad.io/docs/get-started? no_analytics=1"])
    func addsTheHiddenScheme(line: String) {
        #expect(RecognizedAddress.address(in: line, host: "unipad.io") == guide)
    }

    @Test
    func readsTheHostOfTheMarkedLine() throws {
        let value = try #require(RecognizedAddress.address(in: "Q https://unipad.io/docs/get-started?no_analytics=1",
                                                           host: "unipad.io"))
        let components = try #require(URLComponents(string: value))
        #expect(components.host == "unipad.io")
        #expect(components.path == "/docs/get-started")
        #expect(components.queryItems == [URLQueryItem(name: "no_analytics", value: "1")])
    }

    /// Text before the address that could be part of it is kept, so another site never
    /// reads as unipad.io. Letters touching a host shown without its scheme could be part
    /// of that host, so they are kept too.
    @Test(arguments: ["example.com/?next=https://unipad.io/docs/get-started",
                      "example.com/unipad.io/docs/get-started",
                      "evilhttps://unipad.io/docs/get-started",
                      "www.unipad.io/docs/get-started",
                      "xunipad.io/docs/get-started?no_analytics=1",
                      "a-unipad.io/docs/get-started",
                      "Qunipad.io/docs/get-started?no_analytics=1",
                      "x/unipad.io/docs",
                      "Q xunipad.io/docs/get-started",
                      "QQQ https://unipad.io/docs"])
    func keepsAPrefixThatCouldBeAddress(line: String) throws {
        let value = try #require(RecognizedAddress.address(in: line, host: "unipad.io"))
        let host = try #require(URLComponents(string: value)?.host)
        #expect(host != "unipad.io")
    }

    /// Before its address is being edited, Safari shows only the host. Recognition then
    /// reads "unipad.io", with the page menu button beside it on its own line or as "=".
    /// Such a reading never has the guide's path or visit marker, so it cannot pass.
    @Test(arguments: ["unipad.io", "= unipad.io", "\u{200E}unipad.io"])
    func hostOnlyReadingIsNotTheGuide(line: String) throws {
        let value = try #require(RecognizedAddress.address(in: line, host: "unipad.io"))
        let components = URLComponents(string: value)
        #expect(components?.path.hasSuffix("/docs/get-started") != true)
        #expect(components?.queryItems?.contains { $0.name == "no_analytics" } != true)
    }

    @Test
    func ignoresALineWithoutTheHost() {
        #expect(RecognizedAddress.address(in: "Q Search or enter website name", host: "unipad.io") == nil)
    }
}
