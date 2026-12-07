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

    @Test
    func ignoresALineWithoutTheHost() {
        #expect(RecognizedAddress.address(in: "Q Search or enter website name", host: "unipad.io") == nil)
    }
}
