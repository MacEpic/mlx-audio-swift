# Pocket TTS

A lightweight text-to-speech (TTS) model from Kyutai designed to run efficiently on CPUs.

[Blog Post](https://kyutai.org/blog/2026-01-13-pocket-tts)

## Supported Voices

- `alba`
- `marius`
- `javert`
- `jean`
- `fantine`
- `cosette`
- `eponine`
- `azelma`

## CLI Example

```bash
mlx-audio-swift-tts --model mlx-community/pocket-tts --text "Hello world."
```

## Swift Example

```swift
import MLXAudioTTS

let model = try await PocketTTSModel.fromPretrained("mlx-community/pocket-tts")
let audio = try await model.generate(
    text: "Hello world.",
    voice: "alba",
    generationParameters: GenerateParameters()
)
```

## Chunk Metadata Stream

PocketTTS can also stream generated audio with sentence/chunk metadata:

```swift
let stream = model.generatePocketTTSChunkStream(
    text: "Hello world. This is streamed by PocketTTS.",
    voice: "alba",
    refAudio: nil,
    refText: nil,
    language: nil,
    generationParameters: GenerateParameters(),
    streamingInterval: 0.32,
    chunkingStrategy: .sentence(maxTokens: 50)
)

for try await chunk in stream {
    print(
        chunk.textChunkIndex,
        chunk.textChunk,
        chunk.sampleStart,
        chunk.sampleCount
    )
}
```

`PocketTTSAudioChunk` reports sample offsets and sample counts derived from the
audio emitted by the model. The metadata follows PocketTTS' internal text chunks
and is useful for sentence or chunk-level playback timelines. It is not exact
word timing or forced alignment metadata.

The default chunking strategy is `.bestEffort(maxTokens: 50)`, which preserves
PocketTTS' existing behavior of combining adjacent short sentences when they fit
within the token limit. Use `.sentence(maxTokens: 50)` when consumers need each
metadata chunk to correspond to one sentence for sentence-level highlighting.
Sentences that exceed the limit are split at clause punctuation when possible,
then into bounded token windows as a final fallback. Exact sentence mode still
does not provide word-level timestamps.
