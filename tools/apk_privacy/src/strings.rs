//! What can be read out of the compiled code: SDK names and web addresses.

use std::collections::{BTreeMap, BTreeSet};

/// Where the best known tracking SDKs keep their classes. A name match only:
/// code that was renamed, or a tracker nobody knows, isn't found.
const SDKS: [(&str, &str); 28] = [
    ("AdColony", "com/adcolony/"),
    ("Adjust", "com/adjust/sdk/"),
    ("Amazon Ads", "com/amazon/device/ads/"),
    ("Amplitude", "com/amplitude/"),
    ("AppLovin", "com/applovin/"),
    ("AppsFlyer", "com/appsflyer/"),
    ("Braze", "com/braze/"),
    ("Branch", "io/branch/"),
    ("Bugsnag", "com/bugsnag/"),
    ("Chartboost", "com/chartboost/"),
    ("CleverTap", "com/clevertap/"),
    ("Countly", "ly/count/android/"),
    ("Datadog", "com/datadog/"),
    ("Facebook", "com/facebook/"),
    ("Firebase", "com/google/firebase/"),
    ("Flurry", "com/flurry/"),
    ("Google Ads", "com/google/android/gms/ads/"),
    ("Google Analytics", "com/google/android/gms/analytics/"),
    ("Google Play services", "com/google/android/gms/"),
    ("InMobi", "com/inmobi/"),
    ("ironSource", "com/ironsource/"),
    ("Kochava", "com/kochava/"),
    ("Matomo", "org/matomo/"),
    ("Mixpanel", "com/mixpanel/"),
    ("New Relic", "com/newrelic/"),
    ("OneSignal", "com/onesignal/"),
    ("Segment", "com/segment/"),
    ("Sentry", "io/sentry/"),
];

pub fn sdks(dex: &[u8]) -> BTreeSet<&'static str> {
    SDKS.iter()
        .filter(|(_, path)| {
            let class = format!("L{path}");
            contains(dex, class.as_bytes())
        })
        .map(|(name, _)| *name)
        .collect()
}

fn contains(haystack: &[u8], needle: &[u8]) -> bool {
    haystack
        .windows(needle.len())
        .any(|window| window == needle)
}

/// Adds the host of every `http://` and `https://` address in `bytes`.
pub fn hosts(file: &str, bytes: &[u8], found: &mut BTreeMap<String, BTreeSet<String>>) {
    for (at, _) in bytes
        .windows(3)
        .enumerate()
        .filter(|(_, three)| *three == b"://")
    {
        if !bytes[..at].ends_with(b"http") && !bytes[..at].ends_with(b"https") {
            continue;
        }
        let host: String = bytes[at + 3..]
            .iter()
            .take(253)
            .take_while(|byte| byte.is_ascii_alphanumeric() || b".-".contains(byte))
            .map(|byte| byte.to_ascii_lowercase() as char)
            .collect();
        let host = host.trim_end_matches('.');
        if host.contains('.') && !host.starts_with('.') {
            found.entry(host.into()).or_default().insert(file.into());
        }
    }
}
