#!/usr/bin/env python3
"""Ensure Android Gradle build config sets compileSdk >= 37, minSdk >= 24, and coreLibraryDesugaring."""
from pathlib import Path
import os
import re


def patch_settings(has_google_services: bool) -> None:
    if not has_google_services:
        return

    kts = Path("android/settings.gradle.kts")
    if kts.exists():
        text = kts.read_text(encoding="utf-8")
        if "com.google.gms.google-services" not in text and "plugins {" in text:
            text = text.replace(
                "plugins {",
                'plugins {\n    id("com.google.gms.google-services") version "4.4.2" apply false',
                1,
            )
            kts.write_text(text, encoding="utf-8")
            print(f"Patched {kts}")

    groovy = Path("android/settings.gradle")
    if groovy.exists():
        text = groovy.read_text(encoding="utf-8")
        if "com.google.gms.google-services" not in text and "plugins {" in text:
            text = text.replace(
                "plugins {",
                'plugins {\n    id "com.google.gms.google-services" version "4.4.2" apply false',
                1,
            )
            groovy.write_text(text, encoding="utf-8")
            print(f"Patched {groovy}")


def patch_kts(path: Path, has_google_services: bool) -> None:
    text = path.read_text(encoding="utf-8")

    # Apply Google Services plugin only when google-services.json is configured
    if has_google_services and "com.google.gms.google-services" not in text and "plugins {" in text:
        text = text.replace(
            "plugins {",
            'plugins {\n    id("com.google.gms.google-services")',
            1,
        )

    # Add Java Properties imports if missing (for permanent release keystore signing)
    if "import java.util.Properties" not in text:
        text = "import java.io.FileInputStream\nimport java.util.Properties\n\n" + text

    # Ensure compileSdk = 37 (required by permission_handler_android & flutter_secure_storage)
    text = re.sub(
        r"compileSdk\s*=\s*flutter\.compileSdkVersion",
        "compileSdk = 37",
        text,
    )
    text = re.sub(
        r"compileSdk\s*=\s*\d+",
        lambda m: "compileSdk = 37" if int(m.group(0).split("=")[1].strip()) < 37 else m.group(0),
        text,
    )

    # Ensure minSdk = 24
    text = re.sub(
        r"minSdk\s*=\s*flutter\.minSdkVersion",
        "minSdk = 24",
        text,
    )
    text = re.sub(
        r"minSdk\s*=\s*\d+",
        lambda m: "minSdk = 24" if int(m.group(0).split("=")[1].strip()) < 24 else m.group(0),
        text,
    )

    # Ensure targetSdk = 36
    text = re.sub(
        r"targetSdk\s*=\s*flutter\.targetSdkVersion",
        "targetSdk = 36",
        text,
    )
    text = re.sub(
        r"targetSdk\s*=\s*\d+",
        lambda m: "targetSdk = 36" if int(m.group(0).split("=")[1].strip()) < 36 else m.group(0),
        text,
    )

    fallback_ndk = os.environ.get("EKIP_NDK_VERSION", "").strip()
    if fallback_ndk:
        text = re.sub(
            r"ndkVersion\s*=\s*flutter\.ndkVersion",
            f'ndkVersion = "{fallback_ndk}"',
            text,
        )

    # Configure permanent release keystore if android/key.properties is present
    if "keystorePropertiesFile" not in text:
        keystore_loader = (
            "val keystoreProperties = Properties()\n"
            'val keystorePropertiesFile = rootProject.file("key.properties")\n'
            "if (keystorePropertiesFile.exists()) {\n"
            "    keystoreProperties.load(FileInputStream(keystorePropertiesFile))\n"
            "}\n\n"
        )
        text = text.replace("android {", keystore_loader + "android {", 1)

    if 'create("release")' not in text and "buildTypes {" in text:
        signing_block = (
            "    signingConfigs {\n"
            '        create("release") {\n'
            "            if (keystorePropertiesFile.exists()) {\n"
            '                keyAlias = keystoreProperties.getProperty("keyAlias")\n'
            '                keyPassword = keystoreProperties.getProperty("keyPassword")\n'
            '                storeFile = file(keystoreProperties.getProperty("storeFile"))\n'
            '                storePassword = keystoreProperties.getProperty("storePassword")\n'
            "            }\n"
            "        }\n"
            "    }\n\n"
            "    androidResources {\n"
            '        noCompress += listOf("tflite", "lite")\n'
            "    }\n\n"
            "    packaging {\n"
            "        jniLibs {\n"
            "            useLegacyPackaging = true\n"
            "        }\n"
            "    }\n\n    buildTypes {"
        )
        text = text.replace("buildTypes {", signing_block, 1)

    text = re.sub(
        r'signingConfig\s*=\s*signingConfigs\.getByName\("debug"\)',
        'signingConfig = if (keystorePropertiesFile.exists()) signingConfigs.getByName("release") else signingConfigs.getByName("debug")',
        text,
    )

    if "proguard-rules.pro" not in text:
        text = re.sub(
            r'(signingConfig\s*=\s*if\s*\(keystorePropertiesFile\.exists\(\)\)\s*signingConfigs\.getByName\("release"\)\s*else\s*signingConfigs\.getByName\("debug"\))',
            r'\1\n            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")',
            text,
            count=1,
        )

    # Enable coreLibraryDesugaringEnabled in compileOptions
    if "isCoreLibraryDesugaringEnabled" not in text:
        text = re.sub(
            r"(compileOptions\s*\{)",
            r"\1\n        isCoreLibraryDesugaringEnabled = true",
            text,
            count=1,
        )

    # Add desugar_jdk_libs dependency
    if "desugar_jdk_libs" not in text:
        if "dependencies {" in text:
            text = text.replace(
                "dependencies {",
                'dependencies {\n    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")',
                1,
            )
        else:
            text += '\ndependencies {\n    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")\n}\n'

    # Add native Firebase Messaging SDK for Android push notifications
    if "firebase-messaging" not in text and "dependencies {" in text:
        text = text.replace(
            "dependencies {",
            'dependencies {\n    implementation(platform("com.google.firebase:firebase-bom:33.12.0"))\n    implementation("com.google.firebase:firebase-messaging")',
            1,
        )

    path.write_text(text, encoding="utf-8")
    print(f"Patched {path}")


def patch_groovy(path: Path, has_google_services: bool) -> None:
    text = path.read_text(encoding="utf-8")

    if has_google_services and "com.google.gms.google-services" not in text and "plugins {" in text:
        text = text.replace(
            "plugins {",
            'plugins {\n    id "com.google.gms.google-services"',
            1,
        )

    text = re.sub(r"compileSdkVersion\s+flutter\.compileSdkVersion", "compileSdkVersion 37", text)
    text = re.sub(r"compileSdk\s*=\s*flutter\.compileSdkVersion", "compileSdk = 37", text)
    text = re.sub(r"minSdkVersion\s+flutter\.minSdkVersion", "minSdkVersion 24", text)
    text = re.sub(r"minSdk\s*=\s*flutter\.minSdkVersion", "minSdk = 24", text)
    text = re.sub(r"targetSdkVersion\s+flutter\.targetSdkVersion", "targetSdkVersion 36", text)
    text = re.sub(r"targetSdk\s*=\s*flutter\.targetSdkVersion", "targetSdk = 36", text)

    if "aaptOptions" not in text and "android {" in text:
        text = text.replace(
            "android {",
            "android {\n    aaptOptions {\n        noCompress 'tflite', 'lite'\n    }",
            1,
        )

    if "proguard-rules.pro" not in text and "buildTypes {" in text:
        text = re.sub(
            r"(release\s*\{)",
            r"\1\n            proguardFiles getDefaultProguardFile('proguard-android-optimize.txt'), 'proguard-rules.pro'",
            text,
            count=1,
        )

    fallback_ndk = os.environ.get("EKIP_NDK_VERSION", "").strip()
    if fallback_ndk:
        text = re.sub(r"ndkVersion\s+flutter\.ndkVersion", f'ndkVersion "{fallback_ndk}"', text)
        text = re.sub(r"ndkVersion\s*=\s*flutter\.ndkVersion", f'ndkVersion = "{fallback_ndk}"', text)

    if "coreLibraryDesugaringEnabled" not in text:
        text = re.sub(
            r"(compileOptions\s*\{)",
            r"\1\n        coreLibraryDesugaringEnabled true",
            text,
            count=1,
        )

    if "desugar_jdk_libs" not in text:
        if "dependencies {" in text:
            text = text.replace(
                "dependencies {",
                "dependencies {\n    coreLibraryDesugaring 'com.android.tools:desugar_jdk_libs:2.1.4'",
                1,
            )
        else:
            text += "\ndependencies {\n    coreLibraryDesugaring 'com.android.tools:desugar_jdk_libs:2.1.4'\n}\n"

    if "firebase-messaging" not in text and "dependencies {" in text:
        text = text.replace(
            "dependencies {",
            "dependencies {\n    implementation platform('com.google.firebase:firebase-bom:33.12.0')\n    implementation 'com.google.firebase:firebase-messaging'",
            1,
        )

    path.write_text(text, encoding="utf-8")
    print(f"Patched {path}")


def main() -> None:
    has_google_services = Path("android/app/google-services.json").exists()
    patch_settings(has_google_services)

    kts = Path("android/app/build.gradle.kts")
    groovy = Path("android/app/build.gradle")
    if kts.exists():
        patch_kts(kts, has_google_services)
    elif groovy.exists():
        patch_groovy(groovy, has_google_services)
    else:
        raise FileNotFoundError("Could not find android/app/build.gradle(.kts)")


if __name__ == "__main__":
    main()
