import FleckNext
import Testing

struct WebLinkDestinationTests {
    @Test(arguments: [
        "HTTPS://example.test/a%20b?q=%28x%29#fragment",
        "http://example.test:8080/",
        "https://[::1]/",
        "https://my_site.example.com/",
        "https://example.com./path",
        "https://_internal.example.com./",
    ])
    func preservesValidWebDestinations(_ input: String) {
        #expect(WebLinkDestination(input)?.url.absoluteString == input)
    }

    @Test(arguments: [
        ["https://example.test/café", "https://example.test/caf%C3%A9"],
        ["https://bücher.example/", "https://xn--bcher-kva.example/"],
        ["https://example.test/?a=b|c", "https://example.test/?a=b%7Cc"],
        ["https://example.test/?a[]=1", "https://example.test/?a%5B%5D=1"],
        ["https://example.test/a%20b/café", "https://example.test/a%20b/caf%C3%A9"],
        ["https://example.test/?q=%28x|y%29", "https://example.test/?q=%28x%7Cy%29"],
        ["https://example.test/a%2520b/é", "https://example.test/a%2520b/%C3%A9"],
        ["https://bücher.example/#%20é#b", "https://xn--bcher-kva.example/#%20%C3%A9%23b"],
    ])
    func encodesBrowserAddresses(_ pair: [String]) {
        #expect(WebLinkDestination(pair[0])?.url.absoluteString == pair[1])
    }

    @Test(arguments: [
        "", "//example.test/", "example.test", "https:/path", "https:///path",
        "https://user:password@example.test/", "https://example.test/a b",
        "https://example.test/\n", "https://example.test/%oops",
        "https://example.test:65536/", "https://example.test:0/",
        "https://example.test:99999999999999999999/",
        "https://%20/", "https://a%2Fb.test/", "https://.../", "https://./", "https://example.com../",
        "https://-invalid.example/", "https://invalid-.example/", "https://invalid..example/",
        "https://[::::]/",
        "javascript:alert(1)", "file:///tmp/link", "fleck://note/sample",
    ])
    func rejectsUnsupportedDestinations(_ input: String) {
        #expect(WebLinkDestination(input) == nil)
    }
}
