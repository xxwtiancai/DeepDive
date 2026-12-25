"""Editable screening plan. Only verified durations enter the schedule."""

import itertools
from datetime import time
from io import BytesIO

from openpyxl import Workbook, load_workbook
from openpyxl.styles import Alignment, Font, PatternFill
from openpyxl.utils import get_column_letter


def clock(s):
    t = time.fromisoformat(s)
    return t.hour * 60 + t.minute


def schedule(pool, plan):
    days = plan["days"]

    def solve(left, i):
        if i == len(days):
            return []
        d = days[i]
        limit = clock(d["end"]) - clock(d["start"]) - plan["gap"] * (d["count"] - 1)
        for group in itertools.combinations(left, d["count"]):
            if sum(x["minutes"] for x in group) > limit:
                continue
            tail = solve([x for x in left if x not in group], i + 1)
            if tail is not None:
                return [list(group)] + tail
        return None

    if len(pool) < sum(d["count"] for d in days):
        return None
    return solve(pool, 0)


def cell(
    sheet, row, col, value, *, fill="F2F6FC", ink="18243E", bold=False, size=12, formula=False
):
    c = sheet.cell(row, col, value)
    if isinstance(value, str) and not formula:
        c.data_type = "s"
    c.font = Font(name="PingFang SC", size=size, bold=bold, color=ink)
    c.fill = PatternFill("solid", fgColor=fill)
    c.alignment = Alignment(
        horizontal="left" if col == 2 else "center",
        vertical="center",
        shrinkToFit=True,
        indent=1 if col == 2 else 0,
    )
    return c


def sheet(wb, name, widths, title):
    ws = wb.create_sheet(name)
    ws.sheet_view.showGridLines = False
    for i, w in enumerate(widths, 1):
        ws.column_dimensions[get_column_letter(i)].width = w
    ws.merge_cells(start_row=1, start_column=1, end_row=1, end_column=len(widths))
    cell(ws, 1, 1, title, fill="142544", ink="FFFFFF", bold=True, size=19)
    ws.row_dimensions[1].height = 48
    ws.freeze_panes = "A2"
    return ws


def band(ws, r, values, color="2658C9"):
    ws.row_dimensions[r].height = 29
    for i, v in enumerate(values, 1):
        cell(ws, r, i, v, fill=color, ink="FFFFFF", bold=True, size=11)


def workbook(plan, groups, log, goal):
    wb = Workbook()
    wb.remove(wb.active)
    s = sheet(wb, "排片表", [10, 31, 11, 12, 13, 13, 12, 14], "影 展    /    放 映 日 程")
    e = sheet(wb, "片长依据", [8, 28, 10, 24, 13, 64], "片长核对    /    点击站点查看原文")
    band(e, 2, ["场次", "原片名", "年份", "来源", "片长", "网页摘录"])
    i, r = 0, 2
    for day, (d, group) in enumerate(zip(plan["days"], groups, strict=True), 1):
        color = ["2455BD", "097765", "7849B8"][day - 1]
        band(
            s, r, [f"DAY {day}", "片名", "年份", "分钟", "开场", "散场", "间隔", "来源编号"], color
        )
        start = r + 1
        for j, x in enumerate(group):
            i += 1
            r += 1
            s.row_dimensions[r].height = 31
            for k, v in enumerate(
                (
                    f"{i:02}",
                    x["zh"],
                    x["year"],
                    x["minutes"],
                    clock(d["start"]) / 1440 if not j else f"=F{r - 1}+G{r - 1}/1440",
                    f"=E{r}+D{r}/1440",
                    plan["gap"] if j + 1 < len(group) else 0,
                    f"{2 * i - 1} · {2 * i}",
                ),
                1,
            ):
                c = cell(
                    s,
                    r,
                    k,
                    v,
                    fill="F1F5FC" if j % 2 == 0 else "FFFFFF",
                    bold=k in (2, 5, 6),
                    ink=color if k in (1, 5) else "18243E",
                    formula=k in (5, 6),
                )
                if k in (5, 6):
                    c.number_format = "hh:mm"
            for source in x["sources"]:
                n = e.max_row + 1
                e.row_dimensions[n].height = 30
                for k, v in enumerate(
                    (i, x["title"], x["year"], source["site"], x["minutes"], source["quote"]), 1
                ):
                    c = cell(
                        e,
                        n,
                        k,
                        v,
                        fill="EFF5FF" if i % 2 else "FFFFFF",
                        ink="2455BD" if k == 4 else "18243E",
                        size=11,
                    )
                    if k == 4:
                        c.hyperlink = source["url"]
                    if k == 6:
                        c.alignment = Alignment(vertical="center", wrap_text=True)
        r += 1
        band(s, r, ["", "总片长（分钟）", "", "", "截止", "", "余量", ""], color)
        cell(s, r, 4, f"=SUM(D{start}:D{r - 1})", bold=True, formula=True)
        cell(s, r, 6, clock(d["end"]) / 1440, bold=True).number_format = "hh:mm"
        cell(
            s, r, 8, f"=ROUND((F{r}-F{r - 1})*1440,0)", bold=True, formula=True
        ).number_format = '0" 分"'
        r += 2
    trail = sheet(wb, "调研记录", [9, 45, 80], "调研记录    /    本次需求和进度")
    band(trail, 2, ["序号", "任务阶段", "记录"])
    for i, (action, detail) in enumerate([("目标", goal)] + log, 1):
        trail.row_dimensions[i + 2].height = 29
        for col, v in enumerate((i, action, detail), 1):
            cell(trail, i + 2, col, v, fill="EFF5FF" if i % 2 else "FFFFFF", size=11)
    stream = BytesIO()
    wb.save(stream)
    raw = stream.getvalue()
    check = load_workbook(BytesIO(raw))
    assert check["片长依据"].max_row == 2 + sum(map(len, groups)) * 2
    return raw
