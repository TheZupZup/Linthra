# Only for the Android Automotive build. SignInAction reads these two by name to
# put its sign-in button on the media session (see SignInAction.kt).
-keepclassmembers class com.ryanheise.audioservice.AudioService {
    static com.ryanheise.audioservice.AudioService instance;
    android.support.v4.media.session.MediaSessionCompat mediaSession;
}
-keepnames class com.ryanheise.audioservice.AudioService
