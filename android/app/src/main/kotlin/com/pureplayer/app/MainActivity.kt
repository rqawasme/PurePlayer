package com.pureplayer.app

import com.ryanheise.audioservice.AudioServiceActivity

/**
 * Extends [AudioServiceActivity] rather than the usual `FlutterActivity`, which
 * audio_service requires so a single Flutter engine is shared between the UI and
 * the background playback service.
 *
 * PurePlayer's own native code is not attached here but lives in the
 * `pureplayer_media` plugin: Android Auto starts the engine without an activity,
 * and needs the library then too.
 */
class MainActivity : AudioServiceActivity()
