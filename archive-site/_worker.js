const encoder = new TextEncoder();
const noStore = { "Cache-Control": "private, no-store" };

export default {
  async fetch(request, env) {
    const credentials = env.ARCHIVE_BASIC_AUTH;
    if (!credentials) {
      return new Response("Service unavailable", { status: 503, headers: noStore });
    }

    const authorization = request.headers.get("Authorization") ?? "";
    const token = /^Basic +(\S+)$/i.exec(authorization)?.[1] ?? "";
    const received = encoder.encode(token);
    const expected = encoder.encode(btoa(credentials));
    if (received.length !== expected.length || !crypto.subtle.timingSafeEqual(received, expected)) {
      return new Response("Authentication required", {
        status: 401,
        headers: { ...noStore, "WWW-Authenticate": 'Basic realm="Tokyu.rb"' },
      });
    }

    const url = new URL(request.url);
    if (/^\/events(?:\/|$)/.test(url.pathname)) {
      url.pathname = url.pathname.replace(/^\/events(?:\/|$)/, "/archives/");
    } else if (url.pathname === "/archives" || url.pathname === "/archives/") {
      url.pathname = "/";
    } else {
      const asset = await env.ASSETS.fetch(request);
      const response = new Response(asset.body, asset);
      response.headers.set("Cache-Control", noStore["Cache-Control"]);
      return response;
    }

    return new Response(null, {
      status: 302,
      headers: { ...noStore, Location: url.href },
    });
  },
};
