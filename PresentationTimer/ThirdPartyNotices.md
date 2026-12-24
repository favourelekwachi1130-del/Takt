# Third-party notices

Takt uses on-device speech packages. Meeting and rehearsal audio is transcribed
on this iPhone and is not uploaded. First use may download model weights.

Speaker diarization is not enabled. Takt does not invent speaker names.

## WhisperKit (Argmax OSS)

- Package: [argmaxinc/argmax-oss-swift](https://github.com/argmaxinc/argmax-oss-swift) 1.2.0
- Product: WhisperKit
- License: MIT
- Copyright (c) 2024 argmax, inc.

The MIT license text is in [`licenses/argmax-oss-swift-MIT.txt`](licenses/argmax-oss-swift-MIT.txt).
Argmax OSS also vendors Apache-2.0 portions of swift-transformers; see the
upstream [NOTICES](https://github.com/argmaxinc/argmax-oss-swift/blob/v1.2.0/NOTICES) file.

WhisperKit downloads Core ML Whisper weights from
[argmaxinc/whisperkit-coreml](https://huggingface.co/argmaxinc/whisperkit-coreml).
OpenAI Whisper weights are MIT-licensed. See [`licenses/Whisper-MIT.txt`](licenses/Whisper-MIT.txt).

## FluidAudio

- Package: [FluidInference/FluidAudio](https://github.com/FluidInference/FluidAudio) 0.18.8
- License: Apache License 2.0
- Copyright FluidInference

The Apache 2.0 license text is in [`licenses/FluidAudio-Apache-2.0.txt`](licenses/FluidAudio-Apache-2.0.txt).

Takt loads Parakeet Ultra (`AsrModelVersion.ultra`, iOS 17+). Those Core ML
weights are CC-BY-4.0, matching the upstream NVIDIA / moondream checkpoints:

- [FluidInference/parakeet-ultra-coreml](https://huggingface.co/FluidInference/parakeet-ultra-coreml)
- [moondream/parakeet-ultra](https://huggingface.co/moondream/parakeet-ultra)
- [nvidia/parakeet-tdt-0.6b-v3](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3)

CC-BY-4.0 attribution: Parakeet Ultra Core ML weights by FluidInference, derived
from moondream/parakeet-ultra and NVIDIA parakeet-tdt-0.6b-v3, licensed under
[Creative Commons Attribution 4.0](https://creativecommons.org/licenses/by/4.0/).
The license text is in [`licenses/CC-BY-4.0.txt`](licenses/CC-BY-4.0.txt).

## Apple Speech

Apple's on-device `SFSpeechRecognizer` remains the fallback when local models
are missing or fail to load. If neither a local model nor Apple on-device
recognition works, listening stays off.
