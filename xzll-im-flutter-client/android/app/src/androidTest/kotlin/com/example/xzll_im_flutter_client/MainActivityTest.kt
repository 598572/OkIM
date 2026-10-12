package com.example.xzll_im_flutter_client

import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Test
import org.junit.runner.RunWith
import org.junit.runners.Parameterized
import pl.leancode.patrol.PatrolJUnitRunner

// patrol 4.x 官方写法：@RunWith(Parameterized) + PatrolJUnitRunner（由 patrol Flutter plugin 注入 androidTest）
@RunWith(Parameterized::class)
class MainActivityTest(private val dartTestName: String) {

    companion object {
        @JvmStatic
        @Parameterized.Parameters(name = "{0}")
        fun testCases(): Array<Any> {
            val instrumentation = InstrumentationRegistry.getInstrumentation() as PatrolJUnitRunner
            instrumentation.setUp(MainActivity::class.java)
            instrumentation.waitForPatrolAppService()
            return instrumentation.listDartTests()
        }
    }

    @Test
    fun runDartTest() {
        val instrumentation = InstrumentationRegistry.getInstrumentation() as PatrolJUnitRunner
        instrumentation.runDartTest(dartTestName)
    }
}
