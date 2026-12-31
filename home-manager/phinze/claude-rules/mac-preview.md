# Previewing on the Mac

Dev servers here run on foxtrotbase, and Paul's browser is on the Mac. Nothing
is forwarded on its own.

When you start a server Paul will want to open (a UI to look at, an API a Mac
app will call), print its URL as `http://localhost:PORT/` on a line of its
own. Paul ⌘-clicks it in Rex, which forwards a port on the Mac to that port
here and opens it in his browser.

For a quick look, also open the page in a Rex tab, where `tg` draws it with no
forward:

    rex window new "NAME preview" --focus=false -- tg web --scale=2 http://localhost:PORT/

Keep `--scale=2`: `tg` guesses the scale once at startup, and in a background
tab it guesses wrong and draws the page tiny. Still print the link. `tg`
renders with Ladybird, so how a page looks in Safari or Chrome is checked in
the browser, and `agent-browser` still takes the screenshots. A full-window
page holds about 640 MB, so close the tab when the preview is over.

Your own checks (curl, tests, agent-browser) reach the server on foxtrotbase's
localhost and don't need a forward.

Don't run `rex forward open` for this: run here, it listens on foxtrotbase,
not on the Mac. Don't reach for `bankshot wrap` or `bankshot forward` either;
Paul keeps `wrap` for OAuth logins, not previews.
