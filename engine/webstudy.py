"""Read-only, fresh, visible Google Chrome. No access to personal profiles."""

import asyncio
import base64
import ipaddress
import re
from urllib.parse import parse_qs, quote_plus, urldefrag, urlsplit

import tldextract
from playwright.async_api import Error, async_playwright

domains = tldextract.TLDExtract(
    suffix_list_urls=(), include_psl_private_domains=True, cache_dir=None
)


def host(url):
    return urlsplit(url).hostname or ""


def domain(url):
    return domains(host(url)).top_domain_under_public_suffix


def public(url):
    try:
        u = urlsplit(url)
        return bool(
            u.scheme == "https"
            and not u.username
            and not u.password
            and u.port in (None, 443)
            and len(url) < 1024
            and not re.search(r"[\\\s\x00-\x1f]", url)
            and domain(url)
            and not re.search(
                r"(?i)(?:^|/)(?:logout|signin|login|checkout|subscribe|delete|pay|purchase|unsubscribe|download|authorize|confirm|register|account)(?:/|$)|\.(?:zip|dmg|pkg|exe|pdf|mp[34])$",
                u.path,
            )
            and not re.search("(?i)(?:secret|token|password|session|auth|email)=", u.query)
        )
    except ValueError:
        return False


def candidate(url):
    try:
        u = urlsplit(url)
        if u.hostname in ("www.bing.com", "cn.bing.com") and u.path == "/ck/a":
            k = parse_qs(u.query)["u"][0]
            if not k.startswith("a1"):
                return ""
            url = base64.urlsafe_b64decode(k[2:] + "===").decode()
        elif u.hostname in ("duckduckgo.com", "html.duckduckgo.com") and u.path.startswith("/l/"):
            url = parse_qs(u.query)["uddg"][0]
        url = urldefrag(url)[0]
        if public(url) and domain(url) not in (
            "bing.com",
            "duckduckgo.com",
            "google.com",
            "bingj.com",
        ):
            return url
    except (KeyError, ValueError, UnicodeError):
        pass
    return ""


class Chrome:
    async def __aenter__(self):
        self.pw = await async_playwright().start()
        self.browser = await self.pw.chromium.launch(
            channel="chrome",
            headless=False,
            chromium_sandbox=True,
            args=[
                "--window-size=1250,960",
                "--window-position=68,55",
                "--disable-notifications",
                "--disable-features=Translate,TranslateBubbleUI",
            ],
        )
        self.context = await self.browser.new_context(
            no_viewport=True,
            locale="en-US",
            accept_downloads=False,
            service_workers="block",
            permissions=[],
        )
        self.dns = {}
        await self.context.route("**/*", self.restrict)
        await self.context.route_web_socket("**/*", lambda ws: ws.close())
        self.page = await self.context.new_page()
        self.context.on("page", lambda p: asyncio.create_task(p.close()))
        self.page.set_default_timeout(4500)
        return self

    async def __aexit__(self, *args):
        try:
            await self.browser.close()
        finally:
            await self.pw.stop()

    async def restrict(self, route):
        r = route.request
        if (
            r.method != "GET"
            or r.resource_type
            not in ("document", "stylesheet", "script", "image", "font", "xhr", "fetch")
            or not public(r.url)
        ):
            return await route.abort()
        h = host(r.url)
        if h not in self.dns:
            try:
                addrs = await asyncio.wait_for(asyncio.get_running_loop().getaddrinfo(h, 443), 3)
                self.dns[h] = bool(addrs) and all(
                    ipaddress.ip_address(a[4][0]).is_global for a in addrs
                )
            except (TimeoutError, OSError):
                return await route.abort()
        if not self.dns[h]:
            return await route.abort()
        if r.is_navigation_request() and (
            r.frame != self.page.main_frame or domain(r.url) != domain(self.destination)
        ):
            return await route.abort()
        await route.continue_()

    async def load(self, url):
        self.destination = url
        try:
            response = await self.page.goto(url, wait_until="commit", timeout=6800)
            if (
                not response
                or response.status >= 400
                or not public(self.page.url)
                or domain(self.page.url) != domain(url)
            ):
                return ""
            try:
                await self.page.wait_for_load_state("domcontentloaded", timeout=1900)
            except Error:
                pass
            await self.page.wait_for_function(
                "document.body && document.body.innerText.length>150", timeout=2200
            )
            return await self.page.locator("body").inner_text()
        except Error:
            return ""

    async def search(self, query, provider="ddg"):
        base = {
            "bing": "https://www.bing.com/search?q=",
            "ddg": "https://html.duckduckgo.com/html/?q=",
            "google": "https://www.google.com/search?udm=14&q=",
        }[provider]
        text = await self.load(base + quote_plus(query))
        if not text:
            return []
        css = {
            "bing": "#b_results .b_algo h2 a",
            "ddg": "a.result__a",
            "google": "#search a:has(h3)",
        }[provider]
        loc = self.page.locator(css)
        try:
            await loc.first.wait_for(state="visible", timeout=1800)
        except Error:
            return []
        links = await loc.evaluate_all(
            "ls=>ls.filter(l=>l.getClientRects().length).map(l=>[l.innerText,l.href])"
        )
        out = []
        for title, raw in links:
            url = candidate(raw)
            if url and title.strip() and url not in (r["url"] for r in out):
                out.append({"title": title.strip()[:140], "url": url})
        return out[:12]

    async def evidence(self, url, title, year):
        text = await self.load(url)
        if not text or not same_film(title, year, await self.page.title(), text):
            return []
        results = snippets(text)
        if not results:
            return []
        # Show the actual selected passage, including evidence below the fold.
        for row in results[:3]:
            try:
                loc = self.page.get_by_text(row["match"], exact=False).first
                if await loc.count():
                    await loc.evaluate(
                        "(e)=>e.scrollIntoView({behavior:'smooth',block:'center'})", timeout=1200
                    )
                    await asyncio.sleep(0.52)
                    break
            except Error:
                pass
        return results


def normalized(s):
    return re.sub("[^a-z0-9]", "", s.casefold())


def same_film(title, year, heading, text):
    key = normalized(title)
    sample = heading + " " + text[:1100]
    if len(key) < 4:
        present = re.search(r"(?i)(?<![a-z0-9])" + re.escape(title) + r"(?![a-z0-9])", sample)
    else:
        present = key in normalized(sample)
    return bool(key and present and re.search(rf"\b{year}\b", text[:7500]))


MINUTES = re.compile(
    r"(?i)(?<![\d:])(?:(?P<h>[1-3])\s*(?:hours?|hrs?|h)\s*(?P<m>[0-5]?\d)\s*(?:minutes?|mins?|m)\b|(?P<n>[4-9]\d|[12]\d\d)\s*(?:minutes?|mins?|m)\b)"
)


def snippets(text):
    text = " ".join(text.split())
    found = []
    for m in MINUTES.finditer(text[:30000]):
        n = int(m["n"]) if m["n"] else int(m["h"]) * 60 + int(m["m"])
        if 40 <= n <= 240:
            found.append(
                {"minutes": n, "match": m[0], "quote": text[max(0, m.start() - 68) : m.end() + 62]}
            )
    return found[:5]
