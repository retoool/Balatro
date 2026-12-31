plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
}

android {
    namespace = "com.balatro.mobile"
    compileSdk = 35

    defaultConfig {
        applicationId = "com.balatro.mobile"
        minSdk = 24
        targetSdk = 35
        versionCode = 1
        versionName = "1.0.0"
    }

    buildTypes {
        release {
            isMinifyEnabled = false
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
        }
        debug {
            isDebuggable = true
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = "17"
    }

    androidResources {
        // Keep audio/font/image files uncompressed so AssetManager.openFd() works for HTTP Range streaming.
        noCompress += listOf("ogg", "m4a", "ttf", "png")
    }
}

val syncWebAssets = tasks.register<Sync>("syncWebAssets") {
    description = "Sync web/index.html, web/manifest.json, src/ and assets/ into android app assets/www/"
    into(layout.projectDirectory.dir("src/main/assets/www"))
    from(rootProject.projectDir.resolve("../web/index.html"))
    from(rootProject.projectDir.resolve("../web/manifest.json"))
    from(rootProject.projectDir.resolve("../src")) {
        into("src")
    }
    from(rootProject.projectDir.resolve("../assets")) {
        into("assets")
    }
}

tasks.named("preBuild") {
    dependsOn(syncWebAssets)
}

dependencies {
    implementation("androidx.core:core-ktx:1.15.0")
    implementation("androidx.appcompat:appcompat:1.7.0")
    implementation("androidx.activity:activity-ktx:1.9.3")
    implementation("androidx.lifecycle:lifecycle-runtime-ktx:2.8.7")
    implementation("androidx.window:window:1.3.0")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.9.0")
}
