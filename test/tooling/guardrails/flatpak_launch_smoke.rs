use linthra_guardrails::{file, regex, Text};

fn smoke() -> Text {
    file("scripts/flatpak_launch_smoke.sh")
}

#[test]
fn it_installs_only_from_the_local_ci_repository() {
    smoke()
        .has_all(&[
            "REMOTE_NAME=\"linthra-ci-smoke-$$\"",
            "--no-gpg-verify",
            "flatpak --user install -y",
        ])
        .lacks_all(&["https://", "curl ", "wget "]);
}

/// The release path runs this same smoke a second time against the standalone
/// `.flatpak` it is about to attach to a Release, installed the way a user
/// installs it (#618).
#[test]
fn it_can_install_a_standalone_release_bundle() {
    smoke().has_all(&[
        "flatpak --user install -y --bundle \"$BUNDLE_PATH\"",
        "Flatpak bundle not found",
        "INSTALL_SOURCE=\"${1:-repo-ci}\"",
    ]);
}

#[test]
fn it_preserves_pre_existing_linthra_installations() {
    smoke().has_all(&[
        "flatpak --user info \"$APP_ID\"",
        "flatpak --system info \"$APP_ID\"",
        "$APP_ID is already installed",
    ]);
}

#[test]
fn it_starts_the_packaged_app_and_waits_for_a_real_window() {
    smoke().has_all(&[
        "flatpak run \"$APP_ID\"",
        "xwininfo -root -tree",
        "WINDOW_TITLE=\"Linthra\"",
        "xvfb-run --auto-servernum",
        "dbus-run-session",
    ]);
}

/// A window is not enough: the desktop has to recognise it as Linthra (#554).
/// Under Xvfb the sandbox takes its --socket=fallback-x11 path, so both of
/// these are readable as X properties on the packaged app.
#[test]
fn it_holds_the_packaged_window_to_the_application_id_and_its_icon() {
    smoke().has_all(&[
        "xprop is not installed",
        "wait_for_property \"$window_id\" WM_CLASS",
        r#"expected="WM_CLASS(STRING) = \"$APP_ID\", \"$APP_ID\"""#,
        "wait_for_property \"$window_id\" _NET_WM_ICON",
        "carries no _NET_WM_ICON",
    ]);
}

/// The window enters the X tree before GTK has finished realizing it: the
/// title and WM_CLASS come first, the icon last, after the icon-theme lookup.
/// Reading a property once raced that gap and failed the Flatpak build on
/// main, so every read polls to the same deadline as the window itself.
#[test]
fn it_waits_for_window_properties_instead_of_sampling_once() {
    smoke().has_all(&[
        "wait_for_property()",
        "xprop -id \"$1\" \"$2\"",
        "local deadline=$((SECONDS + TIMEOUT_SECONDS))",
        "(( SECONDS < deadline )) || break",
    ]);
}

#[test]
fn it_checks_identity_again_after_a_close_and_reopen() {
    smoke().has_all(&[
        "launch_and_check \"first launch\"",
        "launch_and_check \"reopen after close\"",
    ]);
}

/// A stale or shadowed install launches, titles itself Linthra and carries the
/// right icon: it is just not the build under test. `--version` is answered by
/// the packaged app itself, so it is the one check that can tell.
#[test]
fn it_holds_the_installed_package_to_the_expected_version() {
    smoke().has_all(&[
        "flatpak run \"$APP_ID\" --version",
        "EXPECTED_VERSION_LINE=\"$WINDOW_TITLE $EXPECTED_VERSION\"",
        // Whole-line, so 0.2.7 does not pass against a package on 0.2.70.
        "grep -qxF \"$EXPECTED_VERSION_LINE\"",
        "check_version\n",
    ]);
}

/// CI runs the script from flatpak/, so a relative pubspec.yaml would resolve
/// to nothing and the check would have to be skipped.
#[test]
fn the_expected_version_is_read_from_the_checkout_not_the_caller() {
    smoke().has_all(&[
        "REPO_ROOT=\"$(cd \"$(dirname \"${BASH_SOURCE[0]}\")/..\" && pwd)\"",
        "\"$REPO_ROOT/pubspec.yaml\"",
        "EXPECTED_VERSION=\"${LINTHRA_EXPECTED_VERSION:-}\"",
    ]);
}

/// The script must still contain this expression, and the expression must
/// still pull the version the app reports out of the real pubspec.yaml.
/// Either one drifting alone would compare against the wrong string.
#[test]
fn the_version_expression_yields_the_version_the_app_reports() {
    let expression = r"s/^version:[[:space:]]*\([^[:space:]+]*\).*/\1/p";
    smoke().has(expression);

    let parsed = linthra_guardrails::run(std::process::Command::new("sed").args([
        "-n",
        expression,
        "pubspec.yaml",
    ]));
    parsed.succeeds();
    // test/core/app_info_version_test.dart holds the line it prints to these.
    let app = file("lib/core/app_info.dart");
    let version = app.value(&regex("_devVersionName = '([^']+)'"));
    assert_eq!(parsed.stdout.lines().next(), Some(version));
    app.has_all(&[
        "static const String name = 'Linthra';",
        "static String get versionLine => '$name $version';",
    ]);
}

#[test]
fn it_cleans_up_the_app_and_its_temporary_remote() {
    smoke().has_all(&[
        "flatpak kill \"$APP_ID\"",
        "flatpak --user uninstall -y \"$APP_ID\"",
        "flatpak --user remote-delete \"$REMOTE_NAME\"",
        "trap cleanup EXIT",
    ]);
}
