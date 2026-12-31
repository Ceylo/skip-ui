// Copyright 2026 Skip
package skip.ui

import android.os.Bundle
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.LocalSaveableStateRegistry
import androidx.compose.runtime.saveable.SaveableStateRegistry
import androidx.compose.runtime.saveable.Saver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.unit.Density
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.util.concurrent.atomic.AtomicInteger
import org.junit.Assert.assertEquals
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class DialogSavedStateTests {
    @get:Rule val rule = createAndroidComposeRule<SheetTestActivity>()

    @Test fun sheetContentIsSavedOnlyByItsPresenter() {
        val presenter = SaveableStateRegistry(restoredValues = null, canBeSaved = { true })
        val saves = AtomicInteger()
        val saver = Saver<String, String>(save = { saves.incrementAndGet(); it }, restore = { it })

        rule.setContent {
            CompositionLocalProvider(LocalSaveableStateRegistry provides presenter) {
                SheetPresentation(Binding(get = { true }, set = {}), false, ComposeContext(), {
                    ComposeView {
                        Text(rememberSaveable(saver = saver) { "Sheet draft" })
                    }
                }, null)
            }
        }
        rule.runOnIdle {
            val initial = saves.get()
            presenter.performSave()
            assertTrue("Presenter should own the sheet draft", saves.get() > initial)

            val presenterSaves = saves.get()
            InstrumentationRegistry.getInstrumentation().callActivityOnSaveInstanceState(rule.activity, Bundle())
            assertEquals("The dialog window must not save a second copy", presenterSaves, saves.get())
        }
    }

    @Test fun sheetContentKeepsItsStateThroughADensityChange() {
        assertKeepsStateThroughDensityChange { probe ->
            SheetPresentation(Binding(get = { true }, set = {}), false, ComposeContext(), {
                ComposeView { context ->
                    probe.Record(context)
                    Text("Sheet")
                }
            }, null)
        }
    }

    @Test fun confirmationDialogKeepsItsStateThroughADensityChange() {
        assertKeepsStateThroughDensityChange { probe ->
            val label = ComposeBuilder { context ->
                probe.Record(context)
                Text(verbatim = "Delete").Compose(context)
            }
            ConfirmationDialogPresentation(null, Binding(get = { true }, set = {}), ComposeContext(), Button(action = {}, label = { label }))
        }
    }

    private class StateProbe {
        val restored = mutableListOf<Any?>()

        @Composable fun Record(context: ComposeContext) {
            val state = rememberSaveable(stateSaver = context.stateSaver) { mutableStateOf<Any?>(Any()) }
            remember { restored.add(state.value) }
        }
    }

    private fun assertKeepsStateThroughDensityChange(presentation: @Composable (StateProbe) -> Unit) {
        val density = mutableStateOf(1f)
        val probe = StateProbe()
        rule.setContent {
            CompositionLocalProvider(LocalDensity provides Density(density.value)) { presentation(probe) }
        }
        rule.runOnIdle {
            assertEquals(1, probe.restored.size)
            density.value = 2f
        }
        rule.runOnIdle {
            assertEquals("Material composes the content again in a new dialog", 2, probe.restored.size)
            assertSame(probe.restored.first(), probe.restored.last())
        }
    }
}
