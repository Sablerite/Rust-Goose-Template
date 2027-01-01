plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.plugin.compose")
}

android {
    namespace = "com.example.app"
    compileSdk { version = release(37) { minorApiLevel = 2 } }
    ndkVersion = "28.2.13676358"
    defaultConfig {
        applicationId = "com.example.rgt_app"
        minSdk = 26
        targetSdk = 37
        versionCode = 1
        versionName = "0.1.0"
    }
    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "keep.pro")
        }
    }
    buildFeatures { compose = true }
}

dependencies {
    implementation(platform("androidx.compose:compose-bom:2026.12.00"))
    implementation("androidx.activity:activity-compose:1.13.1")
    implementation("androidx.compose.material3:material3")
    implementation("net.java.dev.jna:jna:5.19.1@aar")
}

/** Compiles the Rust library for phones and the emulator, and writes its Kotlin side. */
abstract class RustBuild @Inject constructor(private val exec: ExecOperations) : DefaultTask() {
    @get:Internal abstract val crate: DirectoryProperty
    @get:Internal abstract val ndk: DirectoryProperty
    @get:Input abstract val release: Property<Boolean>
    @get:OutputDirectory abstract val libraries: DirectoryProperty
    @get:OutputDirectory abstract val kotlin: DirectoryProperty

    @TaskAction
    fun run() {
        val windows = System.getProperty("os.name").startsWith("Windows")
        val prebuilt = ndk.get().asFile.resolve("toolchains/llvm/prebuilt").listFiles()!!.first()
        val profile = if (release.get()) "release" else "debug"
        val out = crate.get().asFile.resolve("target")
        for ((target, abi) in listOf("aarch64-linux-android" to "arm64-v8a", "x86_64-linux-android" to "x86_64")) {
            val clang = prebuilt.resolve("bin/${target}26-clang" + if (windows) ".cmd" else "").path
            val name = target.replace('-', '_')
            exec.exec {
                workingDir(crate)
                environment("CC_$name", clang)
                environment("AR_$name", prebuilt.resolve("bin/llvm-ar").path)
                environment("CARGO_TARGET_${name.uppercase()}_LINKER", clang)
                environment("BINDGEN_EXTRA_CLANG_ARGS_$name", "--sysroot=" + prebuilt.resolve("sysroot").path.replace('\\', '/'))
                commandLine("cargo", "build", "--lib", "--target", target, "--target-dir", out.path)
                if (release.get()) args("--release")
            }
            out.resolve("$target/$profile/libapp.so").copyTo(libraries.get().asFile.resolve("$abi/libapp.so"), true)
        }
        // Read from a debug build, because a release build leaves out the names.
        exec.exec {
            workingDir(crate)
            commandLine("cargo", "build", "--lib", "--example", "bindings", "--target-dir", out.path)
        }
        val library = out.resolve("debug").listFiles()!!.first { it.name in listOf("app.dll", "libapp.so", "libapp.dylib") }
        exec.exec {
            workingDir(crate)
            commandLine(out.resolve("debug/examples/bindings" + if (windows) ".exe" else "").path,
                "generate", library.path, "--language", "kotlin", "--no-format", "--out-dir", kotlin.get().asFile.path)
        }
    }
}

androidComponents {
    onVariants { variant ->
        val rust = tasks.register<RustBuild>("rust${variant.name.replaceFirstChar(Char::uppercase)}") {
            crate = rootProject.layout.projectDirectory.dir("..")
            ndk = sdkComponents.ndkDirectory
            release = variant.buildType == "release"
            // Cargo knows best what has changed.
            outputs.upToDateWhen { false }
        }
        variant.sources.jniLibs!!.addGeneratedSourceDirectory(rust, RustBuild::libraries)
        variant.sources.kotlin!!.addGeneratedSourceDirectory(rust, RustBuild::kotlin)
    }
}
