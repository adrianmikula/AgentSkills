package TODO.group.id.plugin

import com.intellij.testFramework.fixtures.LightJavaCodeInsightFixtureTestCase

/**
 * Fixture test skeleton for PSI/editor/platform behaviour.
 *
 * LightJavaCodeInsightFixtureTestCase boots a lightweight IDE fixture —
 * much faster than a full IDE, but PSI, project model and services work.
 * (JUnit3-style base class: test methods must be named testXxx and the
 * class must have a public no-arg constructor.)
 *
 * Rules:
 * - One behaviour per test; deterministic; no network/real timers.
 * - Access PSI inside the fixture's read-action helpers as required.
 * - Services registered only in plugin.xml need the plugin descriptor loaded
 *   in tests — register test doubles manually when needed.
 * - Dispose everything the test creates (fixture teardown handles most).
 */
class MyFeatureFixtureTest : LightJavaCodeInsightFixtureTestCase() {

    fun testFeatureBehavesCorrectly() {
        myFixture.configureByText("Test.java", """
            public class Test {
                public static void main(String[] args) {}
            }
        """.trimIndent())

        val file = myFixture.file
        assertNotNull(file)

        // TODO: run your logic under test here, e.g. via ReadAction if it touches PSI
        // myFixture.performEditorAction(...) for editor-level checks
    }
}
