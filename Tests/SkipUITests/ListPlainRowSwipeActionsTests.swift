// Copyright 2026 Skip
import SwiftUI
import XCTest

#if SKIP
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.Saver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.test.SemanticsNodeInteraction
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasScrollToIndexAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipe

/// Swipe actions on `List` rows outside a one-view-per-item `ForEach`.
final class ListPlainRowSwipeActionsTests: SkipUITestCase {
    // SKIP INSERT: @get:org.junit.Rule val composeRule = createComposeRule()

    func testSwipeActionsRunOnStaticRow() throws {
        composeRule.setContent { StaticSwipeActionsFixture().Compose() }
        revealAction(on: "First")
        action("Pin").performClick()
        composeRule.onNodeWithText("Last action: Pinned first").assertExists()
    }

    func testSwipeActionsRunOnRowOfMultipleViewForEach() throws {
        composeRule.setContent { MultipleViewForEachSwipeActionsFixture().Compose() }
        revealAction(on: "Title 1")
        action("Pin").performClick()
        composeRule.onNodeWithText("Last action: Pinned 1").assertExists()
    }

    func testSwipeActionsRunOnNestedThreadRows() throws {
        composeRule.setContent { ThreadSwipeActionsFixture().Compose() }
        revealAction(on: "Comment 1")
        action("Reply").performClick()
        composeRule.onNodeWithText("Last action: Replied to 1").assertExists()

        revealAction(on: "Comment 11")
        action("Reply").performClick()
        composeRule.onNodeWithText("Last action: Replied to 11").assertExists()
    }

    func testOpeningSecondRowClosesFirst() throws {
        composeRule.setContent { StaticSwipeActionsFixture().Compose() }
        revealAction(on: "First")
        action("Pin").assertExists()
        revealAction(on: "Second")
        action("Star").assertExists()
        action("Pin").assertDoesNotExist()
    }

    private func action(_ title: String) -> SemanticsNodeInteraction {
        return composeRule.onNode(hasText(title).and(hasClickAction()))
    }

    // Row nodes are only as wide as their text, so swipe the whole list at the row's height.
    private func revealAction(on row: String) {
        let list = composeRule.onNode(hasScrollToIndexAction())
        let rowCenterY = composeRule.onNodeWithText(row).fetchSemanticsNode().boundsInRoot.center.y - list.fetchSemanticsNode().boundsInRoot.top
        list.performTouchInput {
            swipe(Offset(width * Float(0.9), rowCenterY), Offset(width * Float(0.5), rowCenterY), Int64(400))
        }
        composeRule.waitForIdle()
    }
}

struct StaticSwipeActionsFixture: View {
    @State var lastAction = "none"

    var body: some View {
        VStack {
            Text("Last action: \(lastAction)")
            List {
                Text("First")
                    .swipeActions {
                        Button("Pin") { lastAction = "Pinned first" }
                    }
                Text("Second")
                    .swipeActions {
                        Button("Star") { lastAction = "Starred second" }
                    }
            }
        }
    }
}

struct MultipleViewForEachSwipeActionsFixture: View {
    @State var lastAction = "none"

    var body: some View {
        VStack {
            Text("Last action: \(lastAction)")
            List {
                ForEach([0, 1, 2], id: \.self) { item in
                    Text("Title \(item)")
                        .swipeActions {
                            Button("Pin") { lastAction = "Pinned \(item)" }
                        }
                    Text("Detail \(item)")
                }
            }
        }
    }
}

struct ThreadComment: Identifiable {
    let id: Int
    var canReply = true
    var replies: [ThreadComment] = []
}

struct ThreadSwipeActionsFixture: View {
    let comments = [
        ThreadComment(id: 1, replies: [ThreadComment(id: 11), ThreadComment(id: 12, canReply: false)]),
        ThreadComment(id: 2)
    ]
    @State var lastAction = "none"

    var body: some View {
        VStack {
            Text("Last action: \(lastAction)")
            List {
                rows(comments)
            }
        }
    }

    private func rows(_ comments: [ThreadComment]) -> some View {
        ForEach(comments) { comment in
            row(comment)
            if !comment.replies.isEmpty {
                AnyView(rows(comment.replies))
            }
        }
    }

    private func row(_ comment: ThreadComment) -> some View {
        Group {
            if comment.canReply {
                Text("Comment \(comment.id)")
                    .swipeActions {
                        Button("Reply") { lastAction = "Replied to \(comment.id)" }
                    }
            } else {
                Text("Comment \(comment.id)")
            }
        }
        .contextMenu {
            Button("Copy") { lastAction = "Copied \(comment.id)" }
        }
    }
}
#endif
