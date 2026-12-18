# 상대역 음성

Cue는 Supertonic 3 W8-FP32 ONNX 모델을 사용한다. 음성 기능을 처음 사용할 때 모델을 다운로드하고, 이후에는 기기에서 음성을 합성한다. 다운로드할 파일과 버전, 크기, SHA-256은 `assets/voice/pack.json`에 기록한다. 남성 3개와 여성 3개의 목소리를 제공한다.

Android는 ONNX Runtime과 Kotlin 구현을 사용한다. iOS는 ONNX Runtime과 Swift 구현을 사용하며 촬영 중 발화 감지를 위해 `third_party/camera_avfoundation`의 패치를 사용한다. iOS 빌드와 실제 기기 동작은 별도 검증이 필요하다.

모델과 엔진의 라이선스 고지는 `assets/voice/`에 있다. 이전 PRK 엔진은 작업 공간의 별도 보관본으로 이동했다.
