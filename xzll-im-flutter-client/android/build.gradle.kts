import com.android.build.gradle.LibraryExtension

allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

val newBuildDir: Directory =
    rootProject.layout.buildDirectory
        .dir("../../build")
        .get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)
}

subprojects {
    plugins.withId("com.android.library") {
        extensions.findByType(LibraryExtension::class.java)?.let { androidExt ->
            if (androidExt.namespace.isNullOrBlank()) {
                val manifestFile = project.file("src/main/AndroidManifest.xml")
                if (manifestFile.exists()) {
                    val manifestText = manifestFile.readText()
                    val packageName =
                        Regex("""package\s*=\s*"([^"]+)"""")
                            .find(manifestText)
                            ?.groupValues
                            ?.getOrNull(1)

                    if (!packageName.isNullOrBlank()) {
                        androidExt.namespace = packageName
                    }
                }
            }
        }
    }
    // flutter_app_badger 1.5.0 固定 compileSdkVersion 29，与项目 compileSdk 36 冲突
    // （AAPT 报 android:attr/lStar not found）。afterEvaluate 里覆盖为项目编译 SDK，
    // 确保晚于插件自身 android {} 配置执行。
    project.afterEvaluate {
        if (name == "flutter_app_badger") {
            extensions.findByType(LibraryExtension::class.java)?.let { androidExt ->
                androidExt.compileSdk = 36
            }
        }
    }
}

subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
