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
    project.evaluationDependsOn(":app")
}

// Plugin subprojects are built against the app's compileSdk. file_picker 9.2.3
// pins `compileSdk 34`, and a transitive plugin now requires API 36, which AGP
// refuses to link into a 36-compiled app. Raising the floor here is scoped to the
// android extension and avoids forking every plugin's build file.
//
// afterEvaluate is registered only for subprojects that are still pending:
// `evaluationDependsOn(":app")` above evaluates some of them early, and calling
// afterEvaluate on an already-evaluated project throws.
subprojects {
    if (!state.executed) {
        afterEvaluate {
            val android = extensions.findByName("android")
            if (android is com.android.build.gradle.BaseExtension) {
                val current = android.compileSdkVersion
                if (current == null || current == "android-34") {
                    android.compileSdkVersion("android-36")
                }
            }
        }
    }
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
