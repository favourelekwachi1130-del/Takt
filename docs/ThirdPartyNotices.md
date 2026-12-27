# Third-party notices

Takt uses on-device speech packages. Meeting and rehearsal audio is transcribed
on this iPhone and is not uploaded. First use may download model weights.

On-device speaker clustering may run during meetings. Cluster ids are shown only
as anonymous labels such as Speaker 1. Takt does not invent speaker names or
match a voice to a contact.

## WhisperKit (Argmax OSS)

- Package: [argmaxinc/argmax-oss-swift](https://github.com/argmaxinc/argmax-oss-swift) 1.2.0
- Product: WhisperKit
- License: MIT
- Copyright (c) 2024 argmax, inc.

The MIT license text is in [`licenses/argmax-oss-swift-MIT.txt`](licenses/argmax-oss-swift-MIT.txt).
Argmax OSS also vendors Apache-2.0 portions of swift-transformers; see the
upstream [NOTICES](https://github.com/argmaxinc/argmax-oss-swift/blob/v1.2.0/NOTICES) file.

SpeakerKit, from the same package, can cluster voices on-device when its models
load. Takt uses those clusters only as anonymous turn labels.

WhisperKit downloads Core ML Whisper weights from
[argmaxinc/whisperkit-coreml](https://huggingface.co/argmaxinc/whisperkit-coreml).
Alternate listening requests the compressed multilingual weights
(`large-v3-v20240930_turbo_632MB`) when the device can load them.
OpenAI Whisper weights are MIT-licensed. See [`licenses/Whisper-MIT.txt`](licenses/Whisper-MIT.txt).

## FluidAudio

- Package: [FluidInference/FluidAudio](https://github.com/FluidInference/FluidAudio) 0.18.8
- License: Apache License 2.0
- Copyright FluidInference

The Apache 2.0 license text is in [`licenses/FluidAudio-Apache-2.0.txt`](licenses/FluidAudio-Apache-2.0.txt).

FluidAudio can also run on-device speaker clustering. Takt never loads known
speaker profiles and never maps a cluster to a person's name.

Takt loads Parakeet Ultra (`AsrModelVersion.ultra`, iOS 17+). Those Core ML
weights are CC-BY-4.0, matching the upstream NVIDIA / moondream checkpoints:

- [FluidInference/parakeet-ultra-coreml](https://huggingface.co/FluidInference/parakeet-ultra-coreml)
- [moondream/parakeet-ultra](https://huggingface.co/moondream/parakeet-ultra)
- [nvidia/parakeet-tdt-0.6b-v3](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3)

CC-BY-4.0 attribution: Parakeet Ultra Core ML weights by FluidInference, derived
from moondream/parakeet-ultra and NVIDIA parakeet-tdt-0.6b-v3, licensed under
[Creative Commons Attribution 4.0](https://creativecommons.org/licenses/by/4.0/).
The license text is in [`licenses/CC-BY-4.0.txt`](licenses/CC-BY-4.0.txt).

## Duo web simulator

The public site Duo section uses an adapted copy of
[watreesir/duo-web-simulator](https://github.com/watreesir/duo-web-simulator)
1.0.1. Original code, procedural geometry, and documentation are MIT-licensed,
Copyright (c) 2026 watreesir. The license text is in
[`licenses/duo-web-simulator-MIT.txt`](licenses/duo-web-simulator-MIT.txt).

The published viewer bundles Three.js 0.186.0, including RoundedBoxGeometry and
RoomEnvironment. Three.js is MIT-licensed, Copyright © 2010-2026 three.js
authors. The license text is in [`licenses/three-MIT.txt`](licenses/three-MIT.txt).

Takt keeps that project's phone renderer and replaces only the screen images
with Talks captures on the closed outer display, open inner display, book pose,
and laptop pose. The original seven-pose chrome, generated sample art, finish
picker, fold slider, and PNG export stay off the public page.

## Apple Speech

On iOS 26 and later, Takt can use Apple `SpeechAnalyzer` with `SpeechTranscriber`,
and `DictationTranscriber` when that locale has no newer model. Word times and
confidence stay on the device. `SpeechDetector` is a hint only; silence stays in
the CAF recording.

Apple's on-device `SFSpeechRecognizer` remains the Apple path on iOS 17 through
25, and on a locale where neither SpeechTranscriber nor DictationTranscriber can
run. On iOS 26 it is not a fallback when SpeechAnalyzer is available. If no
on-device path meets the quality bar, listening stays off.
