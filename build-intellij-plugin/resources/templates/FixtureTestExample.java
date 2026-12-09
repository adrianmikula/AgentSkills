package TODO.group.id.plugin;

import com.intellij.testFramework.fixtures.JavaCodeInsightTestFixture;
import com.intellij.testFramework.fixtures.LightJavaCodeInsightFixtureTestCase5;
import org.junit.jupiter.api.Test;

/**
 * Fixture test skeleton for PSI/editor/platform behaviour (JUnit 5, Java).
 *
 * Requires in build.gradle.kts:
 *   bundledPlugin("com.intellij.java")            // Java PSI support
 *   testFramework(TestFrameworkType.Platform)
 *   testFramework(TestFrameworkType.Plugin.Java)
 *   testImplementation junit-jupiter + junit-platform-launcher
 *
 * Rules:
 * - One behaviour per test; deterministic; no network/real timers.
 * - Access PSI inside ReadAction.compute(...) (or fixture.performEditorAction
 *   for editor-level checks) — never touch PSI off the EDT/read path.
 * - Services registered only in plugin.xml need the plugin descriptor loaded
 *   in tests — register test doubles manually when needed.
 * - Dispose everything the test creates (fixture teardown handles most).
 * - If the test needs files under testData/, override getRelativePath() /
 *   getTestDataPath() or create src/test/testData/.
 */
public class MyFeatureFixtureTest extends LightJavaCodeInsightFixtureTestCase5 {

    public MyFeatureFixtureTest() {
        // null selects the default LightProjectDescriptor (latest JDK mock).
        super(null);
    }

    @Test
    void featureBehavesCorrectly() {
        JavaCodeInsightTestFixture fixture = getFixture();
        fixture.configureByText("Test.java",
            "public class Test {\n" +
            "    public static void main(String[] args) {}\n" +
            "}\n");

        assertNotNull(fixture.getFile());

        // TODO: run your logic under test here
        // ReadAction.compute(...) for PSI reads
        // fixture.performEditorAction(...) for editor-level checks
    }
}
