// Copyright 2026 Skip
// SPDX-License-Identifier: MPL-2.0
import Foundation
import SwiftUI
import XCTest

#if SKIP
import android.content.Context
import android.content.ContextWrapper
import android.content.Intent
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.test.platform.app.InstrumentationRegistry

final class ShareLinkTests: SkipUITestCase {
    // SKIP INSERT: @get:org.junit.Rule val composeRule = createComposeRule()

    func testSharedTextIsTheItemThenTheMessage() throws {
        let context = StartedIntentRecorder(InstrumentationRegistry.getInstrumentation().targetContext)
        composeRule.setContent {
            CompositionLocalProvider(LocalContext.provides(context)) {
                VStack {
                    ShareLink("With message", item: URL(string: "https://example.org/1")!, message: Text("A message"))
                    ShareLink("Without message", item: URL(string: "https://example.org/2")!)
                }.Compose()
            }
        }
        composeRule.onNodeWithText("With message").performClick()
        XCTAssertEqual(context.sharedText, "https://example.org/1\n\nA message")
        composeRule.onNodeWithText("Without message").performClick()
        XCTAssertEqual(context.sharedText, "https://example.org/2")
    }
}

/// Keeps the share intent instead of opening the chooser.
final class StartedIntentRecorder: ContextWrapper {
    var sharedText: String? = nil

    init(_ base: Context) {
        super.init(base)
    }

    override func startActivity(_ intent: Intent?) {
        let shareIntent = intent?.getParcelableExtra<Intent>(Intent.EXTRA_INTENT)
        sharedText = shareIntent?.getStringExtra(Intent.EXTRA_TEXT)
    }
}
#endif
