// ZMF Hollywood Studios — Mago Mobile Edition · SPDX-License-Identifier: AGPL-3.0-only
// App-level smoke tests (run on an iOS Simulator; they never touch personal media or models).

import XCTest
import ZMFCore
@testable import ZMFMagoMobile

final class AppSmokeTests: XCTestCase {
    func testCatalogHasHonestStatuses() {
        XCTAssertFalse(ModelCatalog.languageModels.isEmpty)
        XCTAssertEqual(ModelCatalog.model("research.video")?.compatibility, .unsupported)
        XCTAssertTrue(ModelCatalog.all.allSatisfy { !$0.license.isEmpty })
    }

    func testRenderSizesAreEven() {
        for p in RenderProfile.allCases {
            for a in AspectRatio.allCases {
                let s = RenderEngine.outputSize(profile: p, aspect: a)
                XCTAssertEqual(Int(s.width) % 2, 0); XCTAssertEqual(Int(s.height) % 2, 0)
            }
        }
    }

    func testNoFeatureClaimsDeviceVerification() {
        XCTAssertFalse(FeatureMatrix.all.contains { $0.status == .deviceVerified })
    }
}
