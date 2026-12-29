# Hardware protocol references

VoiceKey builds on [Misakago/dji-vibe-mic at 60aa228](https://github.com/Misakago/dji-vibe-mic/tree/60aa22836f9722828417f482ea733c8d7becd43d). The [original protocol notes and test fixture sources](https://github.com/Misakago/dji-vibe-mic/blob/60aa22836f9722828417f482ea733c8d7becd43d/Docs/Protocol.md) describe the upstream audio, button and Bluetooth implementation.

In the VoiceKey edition, the input method reads USB microphone audio directly. VoiceKey handles the USB consumer-control pulse as a single tap and does not translate repeated taps into double or triple clicks. See the [VoiceKey guide](VoiceKey.zh-Hans.md) for the supported setup.
