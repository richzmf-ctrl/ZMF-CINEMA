Vendored from https://github.com/soniqo/speech-swift (Apache License 2.0, see LICENSE).
Files: Sources/MossTTSNano/* (MossTTSNano target) and CoreMLLoader.swift, AudioFileLoader.swift, AudioFileStream.swift,
CapturedAudioChunk.swift (excerpt of Protocols.swift),
Logging.swift, CoreMLComputeUnits.swift (from AudioCommon).
Modifications by ZMF Hollywood Studios (2026): removed the Hugging Face downloader entry point
(`fromPretrained`) and the SpeechGenerationModel protocol conformance; the module now builds
without swift-transformers. Model weights (MOSS-TTS-Nano-100M, MOSS-Audio-Tokenizer-Nano) are
Apache-2.0 per the upstream model cards and are NOT bundled — they are installed by the user.
