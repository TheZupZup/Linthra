//! What a manifest lets the app do, and lets other apps do with it, as one
//! line per fact. The baseline file holds the same lines.

use crate::xml::Element;
use std::collections::BTreeSet;

const COMPONENTS: [&str; 5] = [
    "activity",
    "activity-alias",
    "service",
    "receiver",
    "provider",
];

pub fn surface(manifest: &Element) -> BTreeSet<String> {
    let package = manifest.get("package").unwrap_or_default();
    let mut lines = BTreeSet::new();
    if let Some(shared) = manifest.get("sharedUserId") {
        lines.insert(format!("sharedUserId {shared}"));
    }
    for element in &manifest.children {
        let name = element.get("name").unwrap_or("(no name)");
        match element.name.as_str() {
            kind @ ("uses-permission" | "uses-permission-sdk-23") => {
                lines.insert(with_attributes(
                    format!("{kind} {name}"),
                    element,
                    &["minSdkVersion", "maxSdkVersion", "usesPermissionFlags"],
                ));
            }
            kind @ ("permission" | "permission-group" | "permission-tree") => {
                let level = element.get("protectionLevel").unwrap_or("normal");
                let level = if level == "0x2" { "signature" } else { level };
                lines.insert(format!("{kind} {name} protectionLevel={level}"));
            }
            "queries" => {
                for query in &element.children {
                    lines.insert(format!("queries {} {}", query.name, filter_line(query)));
                }
            }
            "application" => {
                lines.extend(application_lines(element));
                for component in &element.children {
                    if COMPONENTS.contains(&component.name.as_str()) {
                        lines.extend(component_lines(component, package));
                    }
                }
            }
            _ => {}
        }
    }
    lines
}

fn with_attributes(mut line: String, element: &Element, names: &[&str]) -> String {
    for name in names {
        if let Some(value) = element.get(name) {
            line += &format!(" {name}={value}");
        }
    }
    line
}

/// The settings that change what others can reach. Each has its line even when
/// it is missing, because for some of them missing means yes.
fn application_lines(application: &Element) -> Vec<String> {
    [
        "allowBackup",
        "debuggable",
        "networkSecurityConfig",
        "requestLegacyExternalStorage",
        "usesCleartextTraffic",
    ]
    .iter()
    .map(|name| {
        let value = application.get(name).unwrap_or("(not set)");
        format!("application {name}={value}")
    })
    .collect()
}

fn component_lines(component: &Element, package: &str) -> Vec<String> {
    let name = component.get("name").unwrap_or("(no name)");
    let name = match name.strip_prefix('.') {
        Some(short) => format!("{package}.{short}"),
        None => name.into(),
    };
    let filters: Vec<&Element> = component.all("intent-filter").collect();
    // Without the attribute, a component with a filter is open to other apps.
    let exported = match component.get("exported") {
        Some(value) => value.into(),
        None => (!filters.is_empty()).to_string(),
    };
    let head = format!("{} {name}", component.name);
    let mut line = with_attributes(
        format!("{head} exported={exported}"),
        component,
        &[
            "permission",
            "readPermission",
            "writePermission",
            "authorities",
            "grantUriPermissions",
        ],
    );
    if let Some(kind) = component.get("foregroundServiceType") {
        let kind = if kind == "0x2" { "mediaPlayback" } else { kind };
        line += &format!(" foregroundServiceType={kind}");
    }
    let mut lines = vec![line];
    for filter in filters {
        lines.push(format!("{head} filter {}", filter_line(filter)));
    }
    lines
}

/// `action=... category=... data=...` for one filter, on one line.
fn filter_line(filter: &Element) -> String {
    if filter.children.is_empty() {
        return with_attributes(String::new(), filter, &["name", "authorities"])
            .trim()
            .into();
    }
    let mut parts: Vec<String> = filter
        .children
        .iter()
        .map(|child| {
            let values: Vec<String> = child
                .attributes
                .iter()
                .map(|(key, value)| match key.as_str() {
                    "name" => value.clone(),
                    _ => format!("{key}:{value}"),
                })
                .collect();
            format!("{}={}", child.name, values.join(","))
        })
        .collect();
    parts.sort();
    parts.join(" ")
}

/// The baseline's lines, without its comments.
pub fn baseline(text: &str) -> BTreeSet<String> {
    text.lines()
        .map(str::trim)
        .filter(|line| !line.is_empty() && !line.starts_with('#'))
        .map(String::from)
        .collect()
}
