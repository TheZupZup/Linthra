//! What is on the screen, out of `uiautomator dump`.

#[derive(Debug, Clone, PartialEq)]
pub struct Node {
    pub text: String,
    pub class: String,
    /// Left, top, right, bottom.
    pub bounds: [i32; 4],
}

impl Node {
    pub fn center(&self) -> (i32, i32) {
        let [left, top, right, bottom] = self.bounds;
        ((left + right) / 2, (top + bottom) / 2)
    }
}

/// Every element of a dump that takes up room, in the order it lists them.
pub fn nodes(dump: &str) -> Vec<Node> {
    dump.split("<node ")
        .skip(1)
        .filter_map(|node| {
            let text = [attribute(node, "text")?, attribute(node, "content-desc")?].join("\n");
            let bounds = bounds(&attribute(node, "bounds")?)?;
            let visible = bounds[2] > bounds[0] && bounds[3] > bounds[1];
            visible.then_some(Node {
                text: text.trim().to_owned(),
                class: attribute(node, "class")?,
                bounds,
            })
        })
        .collect()
}

/// The element that says `label`: one that says just that, or else the
/// smallest one that says it among other things.
pub fn find<'a>(nodes: &'a [Node], label: &str) -> Option<&'a Node> {
    nodes.iter().find(|node| node.text == label).or_else(|| {
        nodes
            .iter()
            .filter(|node| node.text.contains(label))
            .min_by_key(|node| {
                let [left, top, right, bottom] = node.bounds;
                i64::from(right - left) * i64::from(bottom - top)
            })
    })
}

fn attribute(node: &str, name: &str) -> Option<String> {
    let start = node.find(&format!("{name}=\""))? + name.len() + 2;
    let end = start + node[start..].find('"')?;
    Some(
        node[start..end]
            .replace("&#10;", "\n")
            .replace("&lt;", "<")
            .replace("&gt;", ">")
            .replace("&quot;", "\"")
            .replace("&apos;", "'")
            .replace("&amp;", "&"),
    )
}

/// `[0,24][800,96]`
fn bounds(value: &str) -> Option<[i32; 4]> {
    let numbers: Vec<i32> = value
        .split(['[', ']', ','])
        .filter(|part| !part.is_empty())
        .map(|part| part.parse().ok())
        .collect::<Option<_>>()?;
    numbers.try_into().ok()
}

#[cfg(test)]
mod tests {
    use super::*;

    const DUMP: &str = concat!(
        r#"<?xml version='1.0'?><hierarchy rotation="0">"#,
        r#"<node index="0" text="" class="android.view.View" content-desc="Navidrome / Subsonic&#10;Not connected" bounds="[0,100][800,300]">"#,
        r#"<node index="0" text="Rock &amp; Roll" class="android.widget.TextView" content-desc="" bounds="[10,20][110,60]" /></node>"#,
        r#"<node index="1" text="Gone" class="android.widget.TextView" content-desc="" bounds="[0,0][0,0]" /></hierarchy>"#,
    );

    #[test]
    fn reads_texts_descriptions_and_places() {
        let nodes = nodes(DUMP);
        assert_eq!(nodes.len(), 2, "one without a size can't be tapped");
        assert_eq!(nodes[0].text, "Navidrome / Subsonic\nNot connected");
        assert_eq!(nodes[1].text, "Rock & Roll");
        assert_eq!(nodes[1].center(), (60, 40));
    }

    #[test]
    fn prefers_the_exact_label_then_the_smallest_holder() {
        let node = |text: &str, size: i32| Node {
            text: text.to_owned(),
            class: String::new(),
            bounds: [0, 0, size, size],
        };
        let all = [
            node("Sign in to listen", 900),
            node("Sign in now", 50),
            node("Sign in", 100),
        ];
        assert_eq!(find(&all, "Sign in"), Some(&all[2]));
        assert_eq!(find(&all[..2], "Sign in"), Some(&all[1]));
        assert_eq!(find(&all, "Playlists"), None);
    }
}
