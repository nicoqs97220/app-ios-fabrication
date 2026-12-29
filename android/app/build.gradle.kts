plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    id("org.jetbrains.kotlin.plugin.compose")
}

android {
    namespace = "fr.fwi360.monphotobooth"
    compileSdk = 35
    defaultConfig {
        applicationId = "fr.fwi360.monphotobooth"
        minSdk = 26
        targetSdk = 35
        versionCode = 2
        versionName = "1.1.0"
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
        buildConfigField("String", "SERVEUR", "\"${(project.findProperty("serveur") as String?) ?: "https://booth360-galerie.360fwi-workflow-mcp.workers.dev"}\"")
    }
    buildFeatures { compose = true; buildConfig = true }
    // La clé de signature n'est jamais dans le code : elle arrive par l'environnement au moment de fabriquer.
    val cle = System.getenv("CLE_FICHIER")
    signingConfigs { if (cle != null) create("fwi") { storeFile = file(cle); storeType = "PKCS12"; storePassword = System.getenv("CLE_MOT"); keyAlias = "monphotobooth"; keyPassword = System.getenv("CLE_MOT") } }
    buildTypes { release { ndk { abiFilters += listOf("arm64-v8a", "armeabi-v7a") }; isMinifyEnabled = false; signingConfig = signingConfigs.getByName(if (cle != null) "fwi" else "debug") } }
    compileOptions { sourceCompatibility = JavaVersion.VERSION_17; targetCompatibility = JavaVersion.VERSION_17 }
    kotlinOptions { jvmTarget = "17" }
}

dependencies {
    implementation(platform("androidx.compose:compose-bom:2024.12.01"))
    implementation("androidx.compose.material3:material3")
    implementation("androidx.compose.material:material-icons-extended")
    implementation("androidx.activity:activity-compose:1.9.3")
    implementation("androidx.lifecycle:lifecycle-runtime-compose:2.8.7")
    implementation("androidx.camera:camera-camera2:1.4.1")
    implementation("androidx.camera:camera-lifecycle:1.4.1")
    implementation("androidx.camera:camera-view:1.4.1")
    implementation("androidx.exifinterface:exifinterface:1.3.7")
    implementation("androidx.print:print:1.0.0")
    implementation("com.google.zxing:core:3.5.3")
    // Découpe des personnes et repérage des visages, sur l'appareil : modèles inclus dans l'application.
    implementation("com.google.mlkit:segmentation-selfie:16.0.0-beta6")
    implementation("com.google.mlkit:face-detection:16.1.7")
    androidTestImplementation(platform("androidx.compose:compose-bom:2024.12.01"))
    androidTestImplementation("androidx.compose.ui:ui-test-junit4")
    androidTestImplementation("org.jetbrains.kotlinx:kotlinx-coroutines-test:1.8.1")
    androidTestImplementation("androidx.test:runner:1.6.2")
    androidTestImplementation("androidx.test:rules:1.6.1")
    androidTestImplementation("androidx.test.ext:junit:1.2.1")
    debugImplementation("androidx.compose.ui:ui-test-manifest")
}
