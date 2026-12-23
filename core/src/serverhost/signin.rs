//! Automatic sign-in to the engine's web page from the embedded web view.
//!
//! The page lives at `http://127.0.0.1:<web port>/admin/`; its sign-in is an API call, `POST /admin/api/login`.
//! The view runs the script built here once the page has loaded: it posts the stored administrator credentials from
//! the page's own origin, so the engine's `Host`/`Origin` check passes and the session cookie lands in the view's
//! own store, then reloads. If the post is not accepted it fills the page's own sign-in form.
//!
//! The engine takes only [`CONTENT_TYPE`] with `username` and `password` fields (read from 0.44.2); anything else
//! is refused and still counts towards its login rate limit.
//!
//! The script holds the password, so it is built on demand, handed to the view and never logged or stored. The
//! password is embedded only as a JSON string literal with `<`, `>`, `&` and the line separators escaped.

/// The only `Content-Type` the engine's API accepts for a POST, spelled as it compares it.
const CONTENT_TYPE: &str = "application/x-www-form-urlencoded;charset=UTF-8";

/// A JSON string literal safe to place in a script.
fn js_literal(text: &str) -> String {
    let json = serde_json::to_string(text).unwrap_or_else(|_| "\"\"".into());
    json.replace('<', "\\u003c")
        .replace('>', "\\u003e")
        .replace('&', "\\u0026")
        .replace('\u{2028}', "\\u2028")
        .replace('\u{2029}', "\\u2029")
}

/// The script for the page at `origin` (for example `http://127.0.0.1:8080`). It does nothing on any other origin,
/// so the password cannot be sent anywhere else.
pub fn script(origin: &str, username: &str, password: &str) -> String {
    format!(
        r#"(function(){{
var ORIGIN={origin},USER={user},PASS={pass};
if(location.origin!==ORIGIN)return;
var URL='/admin/api/login';
function form(){{
var p=document.querySelector('input[type=password]');if(!p)return;
var f=p.form||document,u=f.querySelector('input[type=text],input[type=email],input:not([type])');
function set(el,v){{var s=Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set;s.call(el,v);el.dispatchEvent(new Event('input',{{bubbles:true}}));el.dispatchEvent(new Event('change',{{bubbles:true}}))}}
if(u)set(u,USER);set(p,PASS);
var b=(p.form||document).querySelector('button[type=submit],input[type=submit],button');if(b)b.click()}}
fetch(URL,{{method:'POST',credentials:'same-origin',headers:{{'Content-Type':'{content_type}'}},body:new URLSearchParams({{username:USER,password:PASS}}).toString()}})
.then(function(r){{if(r.ok)location.reload();else form()}})
.catch(function(){{form()}});
}})();"#,
        origin = js_literal(origin),
        user = js_literal(username),
        pass = js_literal(password),
        content_type = CONTENT_TYPE,
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_password_is_only_a_json_literal() {
        let s = script("http://127.0.0.1:8080", "skradle", "pa\"ss\\w</script>&\n'x");
        assert!(s.contains(r#"PASS="pa\"ss\\w\u003c/script\u003e\u0026\n'x""#), "{s}");
        assert!(!s.contains("</script>"));
    }

    #[test]
    fn the_script_is_bound_to_the_origin_and_the_login_route() {
        let s = script("http://127.0.0.1:8080", "skradle", "secret-password");
        assert!(s.contains(r#"ORIGIN="http://127.0.0.1:8080""#));
        assert!(s.contains("if(location.origin!==ORIGIN)return;"));
        assert!(s.contains("'/admin/api/login'"));
        assert!(s.contains("'Content-Type':'application/x-www-form-urlencoded;charset=UTF-8'"));
        assert!(!s.contains("application/json"));
        assert!(s.contains(r#"USER="skradle""#));
    }

    #[test]
    fn line_separators_and_quotes_in_the_user_name_are_escaped() {
        let s = script("http://127.0.0.1:1", "a\u{2028}b\"", "x");
        assert!(s.contains(r#"USER="a\u2028b\"""#));
        assert!(!s.contains('\u{2028}'));
    }
}
