# ONNX Runtime uses JNI to access these Java classes in release builds.
-keep class ai.onnxruntime.** { *; }

# Cue uses Korean OCR only. The Flutter plugin also contains code paths for
# optional Chinese, Japanese, and Devanagari recognizers that are not included.
-dontwarn com.google.mlkit.vision.text.chinese.**
-dontwarn com.google.mlkit.vision.text.japanese.**
-dontwarn com.google.mlkit.vision.text.devanagari.**

# ML Kit finds its components by reflection (ComponentDiscovery calls each
# registrar's no-argument constructor). Without this R8 removes the
# constructors and text recognition fails in release builds only.
-keep class * implements com.google.firebase.components.ComponentRegistrar { <init>(); }
