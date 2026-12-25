"""Independent checks on the two-day demo after recalculation by LibreOffice."""

import argparse
import re
from pathlib import Path
from urllib.parse import urlsplit

import tldextract
from openpyxl import load_workbook

extract = tldextract.TLDExtract(
    suffix_list_urls=(), cache_dir=None, include_psl_private_domains=True
)


def minutes(t):
    assert t.second == 0
    return t.hour * 60 + t.minute


def verify(path):
    wb = load_workbook(path, data_only=True)
    programme, evidence, log = (wb[s] for s in ("排片表", "片长依据", "调研记录"))
    events = [(action, value) for _, action, value in list(log.values)[2:]]
    changes = [v for action, v in events if action == "修改要求"]
    assert len(changes) == 1
    withdrawn = re.search(r"撤掉《(.*?)》", changes[0])[1]
    old, new = (
        events[: events.index(("修改要求", changes[0]))],
        events[events.index(("修改要求", changes[0])) + 1 :],
    )
    assert any(action.startswith(f"已核对 · {withdrawn}  ") for action, _ in old)
    assert any(action == "重新排期" for action, _ in new)
    visits = [value for action, value in events if action.startswith("访问 · ")]
    searches = [value for action, value in events if action.startswith("比较搜索结果 · ")]
    assert searches and not any(re.search(r"(?i)(?:site:|https?://|www\.)", q) for q in searches)
    titles, originals, links, sites = set(), set(), set(), set()
    assert programme.max_row == 12 and evidence.max_row == 14
    for day, start in enumerate([840, 870]):
        total = 0
        for slot in range(3):
            i = day * 3 + slot
            number, title, year, runtime, opening, end, gap, refs = [
                c.value for c in programme[3 + day * 6 + slot]
            ]
            assert int(number) == i + 1 and title != withdrawn
            titles.add(title)
            assert minutes(opening) == start and minutes(end) == start + runtime
            assert gap == (0 if slot == 2 else 15)
            total += runtime
            start = minutes(end) + gap
            assert refs == f"{2 * i + 1} · {2 * i + 2}"
            domains, names, quotes = set(), set(), set()
            for r in (3 + 2 * i, 4 + 2 * i):
                seq, name, y, site, n, quote = [c.value for c in evidence[r]]
                assert (seq, y, n) == (i + 1, year, runtime)
                link = evidence[f"D{r}"].hyperlink.target
                assert link in visits and urlsplit(link).scheme == "https"
                assert extract(link).top_domain_under_public_suffix == site
                assert re.search(
                    rf"(?i)(?<!\d)(?:{n}|{n // 60}\s*(?:hours?|hrs?|h)\s*0?{n % 60})\s*(?:minutes?|mins?|m)\b",
                    quote,
                )
                links.add(link)
                domains.add(site)
                names.add(name)
                quotes.add(quote)
            assert len(domains) == len(quotes) == 2 and len(names) == 1
            sites.update(domains)
            originals.update(names)
            print(title, runtime, sorted(domains))
        summary = programme[6 + day * 6]
        assert summary[3].value == total and minutes(summary[5].value) == 1200
        assert summary[7].value == 1200 - start >= 0
        print("Day", day + 1, "ends", divmod(start, 60), "spare", 1200 - start)
    assert len(titles) == len(originals) == 6 and len(links) == 12
    print(
        f"PASS. Withdrew {withdrawn}. {len(searches)} queries, {len(visits)} attempted visits, {len(sites)} domains."
    )


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("recalculated_xlsx", type=Path)
    verify(parser.parse_args().recalculated_xlsx)
