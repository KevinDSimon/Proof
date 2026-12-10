import Photos
@testable import ProofUI
import Testing

struct PhotosLinkTests {
    @Test("A cloud identifier saved before macOS 27 and iOS 27 reads back unchanged")
    func savedCloudIdentifierReadsBack() throws {
        // The form PHCloudIdentifier.stringValue wrote: links saved this way must keep resolving
        // and keep matching their edits, which are keyed by this string.
        let saved = "A1B2C3D4-E5F6-7890-ABCD-EF1234567890:001:AbCd/Ef+gHiJkLmNoPq"
        let cloud = try #require(PhotosLink.cloudIdentifier(saved))
        #expect(cloud.archivalStringValue == saved)
    }
}
