package com.ryanheise.just_audio;

import android.content.Context;
import android.media.audiofx.AudioEffect;
import android.media.audiofx.Equalizer;
import androidx.annotation.NonNull;
import androidx.annotation.Nullable;
import io.flutter.embedding.engine.FlutterEngine;
import io.flutter.embedding.engine.FlutterEngine.EngineLifecycleListener;
import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import io.flutter.plugin.common.MethodChannel.MethodCallHandler;
import io.flutter.plugin.common.MethodChannel.Result;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

/**
 * JustAudioPlugin
 */
public class JustAudioPlugin implements FlutterPlugin {
    // Linthra patch: the format of the audio the player is working on, for the
    // "show audio quality" line. What went into the decoder and what the
    // AudioTrack was opened with: numbers and a MIME type only, nothing about
    // the media or its location. It lives here, not on AudioPlayer, so the app
    // can read it without Media3 types on its own classpath (AudioPlayer's
    // supertypes are Media3 interfaces). Static because the app only ever has
    // the one player.
    private static final Object audioFormatLock = new Object();
    private static final Map<String, Object> audioFormat = new HashMap<>();

    static void clearAudioFormat() {
        synchronized (audioFormatLock) {
            audioFormat.clear();
        }
    }

    static void putAudioFormat(String key, @Nullable Object value) {
        // Format.NO_VALUE (-1) and C.RATE_UNSET_INT mean "not stated".
        if (value == null || (value instanceof Integer && (Integer) value <= 0)) {
            return;
        }
        synchronized (audioFormatLock) {
            audioFormat.put(key, value);
        }
    }

    public static Map<String, Object> audioFormatSnapshot() {
        synchronized (audioFormatLock) {
            return new HashMap<>(audioFormat);
        }
    }

    // Linthra patch: Android's own equalizer, on the player's audio session.
    // Upstream's AndroidEqualizer creates the effect with every player, on or
    // off, and a device that refuses it fails the load. This one exists only
    // while it is on, and a refusal is an answer. Levels are millibels, as
    // Android has them. It lives here because the app's own channels need the
    // activity, which Android Auto plays without.
    private static final class EqualizerHandler implements MethodCallHandler {
        private Equalizer equalizer;

        @Override
        public void onMethodCall(@NonNull MethodCall call, @NonNull Result result) {
            try {
                switch (call.method) {
                case "isSupported":
                    result.success(isSupported());
                    break;
                case "open":
                    release();
                    equalizer = new Equalizer(0, (int) call.argument("sessionId"));
                    result.success(describe(equalizer));
                    break;
                case "setLevels":
                    result.success(setLevels(call.argument("levels")));
                    break;
                case "release":
                    release();
                    result.success(null);
                    break;
                default:
                    result.notImplemented();
                    break;
                }
            } catch (RuntimeException e) {
                // No such effect on this device, or the audio server let go of
                // it. The class name says which, and playback goes on without.
                release();
                result.error("equalizer", e.getClass().getSimpleName(), null);
            }
        }

        private static boolean isSupported() {
            AudioEffect.Descriptor[] effects = AudioEffect.queryEffects();
            if (effects == null) return false;
            for (AudioEffect.Descriptor effect : effects) {
                if (AudioEffect.EFFECT_TYPE_EQUALIZER.equals(effect.type)) return true;
            }
            return false;
        }

        private static Map<String, Object> describe(Equalizer equalizer) {
            List<Integer> centers = new ArrayList<>();
            for (short band = 0; band < equalizer.getNumberOfBands(); band++) {
                centers.add(equalizer.getCenterFreq(band));
            }
            short[] range = equalizer.getBandLevelRange();
            Map<String, Object> description = new HashMap<>();
            description.put("centersMilliHz", centers);
            description.put("minLevel", (int) range[0]);
            description.put("maxLevel", (int) range[1]);
            return description;
        }

        // Whether the effect is on with these levels. It isn't when there is
        // none, or when another app's equalizer holds this session.
        private boolean setLevels(List<Integer> levels) {
            if (equalizer == null || !equalizer.hasControl()) return false;
            for (int band = 0; band < levels.size(); band++) {
                equalizer.setBandLevel((short) band, levels.get(band).shortValue());
            }
            return equalizer.setEnabled(true) == AudioEffect.SUCCESS;
        }

        void release() {
            if (equalizer == null) return;
            equalizer.release();
            equalizer = null;
        }
    }

    private MethodChannel channel;
    private MainMethodCallHandler methodCallHandler;
    private MethodChannel equalizerChannel;
    private final EqualizerHandler equalizerHandler = new EqualizerHandler();

    @Override
    public void onAttachedToEngine(@NonNull FlutterPluginBinding binding) {
        Context applicationContext = binding.getApplicationContext();
        BinaryMessenger messenger = binding.getBinaryMessenger();
        methodCallHandler = new MainMethodCallHandler(applicationContext, messenger);

        channel = new MethodChannel(messenger, "com.ryanheise.just_audio.methods");
        channel.setMethodCallHandler(methodCallHandler);
        equalizerChannel = new MethodChannel(messenger, "com.ryanheise.just_audio.linthra_equalizer");
        equalizerChannel.setMethodCallHandler(equalizerHandler);
        @SuppressWarnings("deprecation")
        FlutterEngine engine = binding.getFlutterEngine();
        engine.addEngineLifecycleListener(new EngineLifecycleListener() {
            @Override
            public void onPreEngineRestart() {
                equalizerHandler.release();
                methodCallHandler.dispose();
            }

            @Override
            public void onEngineWillDestroy() {
            }
        });
    }

    @Override
    public void onDetachedFromEngine(@NonNull FlutterPluginBinding binding) {
        methodCallHandler.dispose();
        methodCallHandler = null;

        channel.setMethodCallHandler(null);
        equalizerChannel.setMethodCallHandler(null);
        equalizerHandler.release();
    }
}
