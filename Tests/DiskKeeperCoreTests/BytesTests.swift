import Testing
@testable import DiskKeeperCore

@Suite struct BytesTests {
    @Test(arguments: [
        ("63.73GB", Int64(63_730_000_000)),
        ("536.6kB", Int64(536_600)),
        ("0B", Int64(0)),
        ("737MB", Int64(737_000_000)),
        ("1.2TB", Int64(1_200_000_000_000)),
        ("12.3GB (45%)", Int64(12_300_000_000)),
        ("", Int64(0)),
    ])
    func parsesDockerSizes(input: String, expected: Int64) {
        #expect(Bytes.parseDocker(input) == expected)
    }

    @Test func formatsLikeFinder() {
        #expect(Bytes.format(0) == "0 B")
        #expect(Bytes.format(999) == "999 B")
        #expect(Bytes.format(1_500_000) == "1.5 MB")
        #expect(Bytes.format(63_730_000_000) == "63.7 GB")
        #expect(Bytes.format(113_000_000_000) == "113 GB")
    }
}
