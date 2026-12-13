package com.scribe_me.app

import android.app.Application

/**
 * Application entry point.
 *
 * Kept intentionally empty: Flutter's embedding performs the engine and plugin
 * registration, and the native services are started on demand from Dart through
 * the platform channels in [MainActivity]. This mirrors the studied app's
 * application class, which is likewise a no-op hook point.
 */
class ScribeMeApplication : Application()
