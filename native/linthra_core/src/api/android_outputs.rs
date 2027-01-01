//! Android's audio outputs for Dart (`android_outputs`).

use flutter_rust_bridge::frb;

use crate::android_outputs::outputs;

/// One output as Android lists it.
pub struct AndroidListedOutput {
    pub number: i32,
    pub device_type: i32,
    pub product: String,
}

/// One the listener can choose: its number until it is unplugged, the id its
/// choice is kept by, and what it calls itself, where that says anything.
pub struct AndroidOutput {
    pub number: i32,
    pub id: String,
    pub name: String,
}

#[frb(sync)]
pub fn android_outputs(listed: Vec<AndroidListedOutput>) -> Vec<AndroidOutput> {
    let listed: Vec<_> = listed
        .into_iter()
        .map(|o| (o.number, o.device_type, o.product))
        .collect();
    outputs(&listed)
        .into_iter()
        .map(|o| AndroidOutput {
            number: o.number,
            id: o.id,
            name: o.name,
        })
        .collect()
}
