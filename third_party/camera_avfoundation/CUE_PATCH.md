# Cue camera audio integration

Based on `camera_avfoundation` 0.11.1 from pub.dev. During recording,
`DefaultCamera` posts each audio sample on `cue.camera.audioSample`.
Cue's iOS turn detector reads that sample synchronously, using the camera's
microphone stream without opening a second input. Keep this hook when updating
the upstream package.
