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

## Duo Web Simulator and three.js

The public site’s iPhone Duo stage uses a procedural foldable model ported from
[watreesir/duo-web-simulator](https://github.com/watreesir/duo-web-simulator)
and three.js 0.186.0. Both are MIT. Screen artwork is Takt’s own captures.
Apple tour binaries, scene files, and wallpapers are not included.

- Duo Web Simulator copyright (c) 2026 watreesir. License text:
  [`licenses/duo-web-simulator-MIT.txt`](licenses/duo-web-simulator-MIT.txt)
- three.js copyright © 2010-2026 three.js authors. License text:
  [`licenses/three-MIT.txt`](licenses/three-MIT.txt)

## Apple Speech

Apple's on-device `SFSpeechRecognizer` remains the fallback when local models
are missing or fail to load. If neither a local model nor Apple on-device
recognition works, listening stays off.
