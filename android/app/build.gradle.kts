import java.util.Properties

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
    id("com.google.gms.google-services")
}

// مفتاح التوقيع الدائم خارج المستودع، ومساره وكلمته في `android/key.properties`
// (متجاهَل في git). ضياعه يعني ألّا يقبل أي هاتف تحديثاً فوق النسخة المثبّتة.
val signingFile = rootProject.file("key.properties")
val signing = Properties().apply {
    if (signingFile.exists()) signingFile.inputStream().use { load(it) }
}

android {
    // **يجب أن يطابق `package_name` في google-services.json.**
    //
    // كان `com.example.sham_delivery` — وهو الاسم الذي يولّده `flutter
    // create`، ولا يجوز نشره على المتجر أصلاً. ومع عدم تطابقه ترفض Firebase
    // الإقلاع بـ«No matching client found for package name»، فلا إشعارات.
    namespace = "com.sawalancer.shamstores"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        // flutter_local_notifications يستعمل واجهات java.time التي لا توجد
        // قبل أندرويد ٢٦؛ التحلية تُوفّرها للأجهزة الأقدم. وبدونها يفشل
        // البناء بـ«requires core library desugaring».
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.sawalancer.shamstores"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (signingFile.exists()) {
            create("release") {
                storeFile = file(signing.getProperty("storeFile"))
                storePassword = signing.getProperty("storePassword")
                keyAlias = signing.getProperty("keyAlias")
                keyPassword = signing.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            // جهازٌ بلا المفتاح يبني للتجربة وحدها — ونسخته لا تُوزَّع
            if (!signingFile.exists()) {
                logger.warn("⚠️ android/key.properties غير موجود: النسخة موقّعة بمفتاح تجريبي ولا تصلح للتوزيع")
            }
            signingConfig = signingConfigs.getByName(if (signingFile.exists()) "release" else "debug")
        }
    }
}

flutter {
    source = "../.."
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}

kotlin {
    compilerOptions {
        jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17)
    }
}
