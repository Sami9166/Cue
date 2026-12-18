Pod::Spec.new do |s|
  s.name = 'onnxruntime-objc'
  s.version = '1.23.2'
  s.summary = 'Microsoft ONNX Runtime Objective-C bindings and iOS XCFramework'
  s.homepage = 'https://github.com/microsoft/onnxruntime'
  s.license = { :type => 'MIT', :file => 'LICENSE' }
  s.authors = { 'ONNX Runtime' => 'onnxruntime@microsoft.com' }
  s.source = { :git => 'https://github.com/microsoft/onnxruntime.git',
               :commit => 'a83fc4d58cb48eb68890dd689f94f28288cf2278' }
  s.ios.deployment_target = '15.5'
  s.static_framework = true
  s.requires_arc = true
  s.libraries = 'c++'
  s.weak_frameworks = 'CoreML'
  s.compiler_flags = '-std=c++17 -fobjc-arc-exceptions'
  s.source_files = 'objectivec/*.{h,mm}', 'objectivec/include/*.h'
  s.exclude_files = 'objectivec/ort_{checkpoint,training_session}*', 'objectivec/include/ort_{checkpoint,training_session}*'
  s.public_header_files = 'objectivec/include/*.h'
  s.vendored_frameworks = 'onnxruntime.xcframework'
  s.pod_target_xcconfig = {
    'HEADER_SEARCH_PATHS' => '$(inherited) "$(PODS_TARGET_SRCROOT)/onnxruntime.xcframework/ios-arm64/onnxruntime.framework/Headers"',
  }

  # Use Microsoft's published iOS binary when the CocoaPods CDN origin fails TLS.
  s.prepare_command = <<-SH
    set -eu
    tmp=$(mktemp -d)
    trap 'rm -rf "$tmp"' EXIT
    curl -fsSL --retry 3 https://api.nuget.org/v3-flatcontainer/microsoft.ml.onnxruntime/1.23.2/microsoft.ml.onnxruntime.1.23.2.nupkg -o "$tmp/ort.nupkg"
    printf '%s  %s\\n' '25fe172f7fcdf34f2b5b02c8b997f6b88abc282956849d4af4335af23d0c4e4a' "$tmp/ort.nupkg" | shasum -a 256 -c -
    unzip -p "$tmp/ort.nupkg" runtimes/ios/native/onnxruntime.xcframework.zip > "$tmp/ort.zip"
    unzip -q "$tmp/ort.zip"
    test -f onnxruntime.xcframework/ios-arm64/onnxruntime.framework/Headers/onnxruntime_c_api.h
  SH
end
