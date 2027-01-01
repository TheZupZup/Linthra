package com.ryanheise.just_audio;

import android.content.Context;
import android.media.AudioDeviceCallback;
import android.media.AudioDeviceInfo;
import android.media.AudioManager;
import android.media.audiofx.AudioEffect;
import android.media.audiofx.Equalizer;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import androidx.annotation.NonNull;
import androidx.annotation.Nullable;
import androidx.annotation.RequiresApi;
import androidx.media3.exoplayer.ExoPlayer;
import androidx.media3.exoplayer.mediacodec.MediaCodecInfo;
import androidx.media3.exoplayer.mediacodec.MediaCodecSelector;
import io.flutter.embedding.engine.FlutterEngine;
import io.flutter.embedding.engine.FlutterEngine.EngineLifecycleListener;
import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import io.flutter.plugin.common.MethodChannel.MethodCallHandler;
import io.flutter.plugin.common.MethodChannel.Result;
import java.util.ArrayList;
import java.util.Collections;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.WeakHashMap;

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

    /**
     * Linthra patch: the output device and the kind of decoder the listener
     * chose, for the players there are and the ones made later. Nothing chosen is
     * exactly what Android and ExoPlayer do by themselves.
     *
     * <p>The device is only a preference to Android: it goes back to its own
     * routing when the device is unplugged. Audio focus, the session and its
     * volume stay as they are. Everything runs on the main thread, as ExoPlayer
     * does here.
     */
    static final class LinthraAudioOutput implements MethodCallHandler {
        private static final String CHANNEL = "com.ryanheise.just_audio.linthra_output";
        private static final int DECODERS_AUTOMATIC = 0;
        private static final int DECODERS_HARDWARE_FIRST = 1;

        @Nullable private static AudioDeviceInfo device;
        private static volatile int decoders = DECODERS_AUTOMATIC;
        private static final Set<ExoPlayer> players =
                Collections.newSetFromMap(new WeakHashMap<ExoPlayer, Boolean>());

        /** Lists the decoders of a format, the kind asked for first. */
        static final MediaCodecSelector DECODERS = (mimeType, secure, tunneling) -> {
            List<MediaCodecInfo> found =
                    MediaCodecSelector.DEFAULT.getDecoderInfos(mimeType, secure, tunneling);
            int wanted = decoders;
            if (wanted == DECODERS_AUTOMATIC) return found;
            List<MediaCodecInfo> sorted = new ArrayList<>();
            List<MediaCodecInfo> others = new ArrayList<>();
            for (MediaCodecInfo info : found) {
                boolean first = wanted == DECODERS_HARDWARE_FIRST ? !info.softwareOnly : info.softwareOnly;
                (first ? sorted : others).add(info);
            }
            sorted.addAll(others);
            return sorted;
        };

        private final AudioManager audioManager;
        private final MethodChannel channel;
        @Nullable private Object callback;

        LinthraAudioOutput(Context context, BinaryMessenger messenger) {
            audioManager = (AudioManager) context.getSystemService(Context.AUDIO_SERVICE);
            channel = new MethodChannel(messenger, CHANNEL);
            channel.setMethodCallHandler(this);
        }

        static void attach(ExoPlayer player) {
            players.add(player);
            if (Build.VERSION.SDK_INT >= 23 && device != null) player.setPreferredAudioDevice(device);
        }

        static void detach(ExoPlayer player) {
            players.remove(player);
        }

        @Override
        public void onMethodCall(@NonNull MethodCall call, @NonNull Result result) {
            try {
                switch (call.method) {
                case "devices":
                    result.success(Build.VERSION.SDK_INT >= 23 ? devices() : new ArrayList<>());
                    break;
                case "watch":
                    if (Build.VERSION.SDK_INT >= 23) watch();
                    result.success(null);
                    break;
                case "select":
                    result.success(Build.VERSION.SDK_INT >= 23 && select((Integer) call.argument("id")));
                    break;
                case "setDecoders":
                    decoders = (int) call.argument("order");
                    result.success(null);
                    break;
                default:
                    result.notImplemented();
                    break;
                }
            } catch (RuntimeException e) {
                result.error("output", e.getClass().getSimpleName(), null);
            }
        }

        @RequiresApi(23)
        private List<Map<String, Object>> devices() {
            List<Map<String, Object>> list = new ArrayList<>();
            for (AudioDeviceInfo info : audioManager.getDevices(AudioManager.GET_DEVICES_OUTPUTS)) {
                Map<String, Object> entry = new HashMap<>();
                entry.put("id", info.getId());
                entry.put("type", info.getType());
                entry.put("name", String.valueOf(info.getProductName()));
                list.add(entry);
            }
            return list;
        }

        // Null hands the choice back to Android. False when the device is gone.
        @RequiresApi(23)
        private boolean select(@Nullable Integer id) {
            AudioDeviceInfo chosen = null;
            if (id != null) {
                for (AudioDeviceInfo info : audioManager.getDevices(AudioManager.GET_DEVICES_OUTPUTS)) {
                    if (info.getId() == id) chosen = info;
                }
                if (chosen == null) return false;
            }
            device = chosen;
            for (ExoPlayer player : players) {
                player.setPreferredAudioDevice(chosen);
            }
            return true;
        }

        @RequiresApi(23)
        private void watch() {
            if (callback != null) return;
            AudioDeviceCallback listener = new AudioDeviceCallback() {
                @Override
                public void onAudioDevicesAdded(AudioDeviceInfo[] added) {
                    channel.invokeMethod("devicesChanged", null);
                }

                @Override
                public void onAudioDevicesRemoved(AudioDeviceInfo[] removed) {
                    channel.invokeMethod("devicesChanged", null);
                }
            };
            audioManager.registerAudioDeviceCallback(listener, new Handler(Looper.getMainLooper()));
            callback = listener;
        }

        void dispose() {
            if (Build.VERSION.SDK_INT >= 23 && callback != null) {
                audioManager.unregisterAudioDeviceCallback((AudioDeviceCallback) callback);
                callback = null;
            }
            channel.setMethodCallHandler(null);
        }
    }

    private MethodChannel channel;
    private MainMethodCallHandler methodCallHandler;
    private MethodChannel equalizerChannel;
    private final EqualizerHandler equalizerHandler = new EqualizerHandler();
    private LinthraAudioOutput audioOutput;

    @Override
    public void onAttachedToEngine(@NonNull FlutterPluginBinding binding) {
        Context applicationContext = binding.getApplicationContext();
        BinaryMessenger messenger = binding.getBinaryMessenger();
        methodCallHandler = new MainMethodCallHandler(applicationContext, messenger);

        channel = new MethodChannel(messenger, "com.ryanheise.just_audio.methods");
        channel.setMethodCallHandler(methodCallHandler);
        equalizerChannel = new MethodChannel(messenger, "com.ryanheise.just_audio.linthra_equalizer");
        equalizerChannel.setMethodCallHandler(equalizerHandler);
        audioOutput = new LinthraAudioOutput(applicationContext, messenger);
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
        audioOutput.dispose();
        equalizerHandler.release();
    }
}
