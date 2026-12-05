import json
import os
import re
import subprocess
import threading
from datetime import date, datetime
from pathlib import Path
import tkinter as tk
from tkinter import filedialog, font as tkfont, messagebox, ttk

import site_cache_sync
import toolbox_data
import vip_data

try:
    from PIL import Image, ImageDraw, ImageFont, ImageTk
except Exception:
    Image = None
    ImageDraw = None
    ImageFont = None
    ImageTk = None


BG = "#181B1F"
SURFACE = "#22262B"
SURFACE_ALT = "#2A2F35"
TEXT = "#E8EAED"
MUTED = "#A6ADB6"
ACCENT = "#4C8DF6"
SUCCESS = "#2ECC71"
DANGER = "#E74C3C"
PENDING = "#6B7280"
BORDER = "#3A4048"

GLOBAL_CARDS = [
    ("core", "核心数据", "活动 ID · 中文名 · 英文名 · 音乐 · 显示 · 开发商 · 发行商 · 发行日期 · 标签"),
    ("shop", "商店数据", "活动 ID · 版本/DLC 价格 · 包含内容 · 地图代码"),
    ("library", "库存数据", "人名 · 活动标识商品名"),
    ("account", "账号数据", "昵称 · 用户名 · 密码 · 媒体机构"),
    ("title", "称号数据", "昵称 · [等级]称号"),
    ("update", "更新日志", "版本 · 内容，空行分隔多条"),
]

ACTIVITY_CARDS = [
    ("achievements", "成就数据", "《奖杯组》 · [等级]成就名 · 说明"),
    ("review", "测评数据", "机构 · 分数 · 测评文本，--- 分隔分类"),
    ("list", "资源列表数据", "文件名 · 标题 · 分类，空行分段"),
    ("schedule", "日程数据", "日期 · 日程"),
    ("news", "热点数据", "日期时间 · 标题 · 正文 · 缩进评论"),
    ("points", "关键词数据", "关键词，支持换行、逗号或顿号分隔"),
]

TXT_FILE_NAMES = {
    "core": "core.txt",
    "shop": "shop.txt",
    "library": "library.txt",
    "account": "account.txt",
    "title": "title.txt",
    "update": "update.txt",
    "achievements": "achievements.txt",
    "review": "review.txt",
    "list": "list.txt",
    "schedule": "date.txt",
    "news": "news.txt",
    "points": "points.txt",
}

EMOJI_FONT_PATH = "C:/Windows/Fonts/seguiemj.ttf"
EMOJI_CLUSTER = re.compile(
    "[\U0001F1E6-\U0001FAFF\u2600-\u27BF\u2B00-\u2BFF\u2300-\u23FF]"
    "(?:[\uFE0F\U0001F3FB-\U0001F3FF]|\u200D[\U0001F1E6-\U0001FAFF\u2600-\u27BF])*"
)


def run_hidden(command, cwd=None):
    result = subprocess.run(
        command,
        cwd=str(cwd) if cwd else None,
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
        creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0),
    )
    output = (result.stdout or "") + (result.stderr or "")
    return result.returncode, output


def run_streaming(command, cwd=None, on_output=None, timeout=300):
    """Runs a command, feeding merged stdout/stderr to `on_output` live.

    Git is forced non-interactive: credential prompts that cannot be answered
    from the Windows credential manager fail fast with a readable error instead
    of hanging the publish page forever.
    """
    env = os.environ.copy()
    env["GIT_TERMINAL_PROMPT"] = "0"
    env["GCM_INTERACTIVE"] = "never"
    process = subprocess.Popen(
        command,
        cwd=str(cwd) if cwd else None,
        stdin=subprocess.DEVNULL,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
        encoding="utf-8",
        errors="replace",
        creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0),
        env=env,
    )
    chunks = []
    timed_out = threading.Event()

    def on_timeout():
        timed_out.set()
        try:
            process.kill()
        except Exception:
            pass

    timer = threading.Timer(timeout, on_timeout)
    timer.daemon = True
    timer.start()
    try:
        assert process.stdout is not None
        for line in process.stdout:
            chunks.append(line)
            if on_output:
                on_output(line)
        if timed_out.is_set():
            note = f"\n[超过 {timeout} 秒无结果，已终止]\n"
            chunks.append(note)
            if on_output:
                on_output(note)
        code = process.wait()
    finally:
        timer.cancel()
    return code, "".join(chunks)


def find_tools_exe(site_root):
    candidates = [
        site_root / "build" / "tools" / "bin" / "fgexpig-tools.exe",
        site_root / "build" / "rust" / "target" / "release" / "fgexpig-tools.exe",
    ]
    return next((path for path in candidates if path.is_file()), None)


def parse_release_date(value):
    match = re.search(r"(\d{4})\D+(\d{1,2})\D+(\d{1,2})", str(value or ""))
    if not match:
        return None
    try:
        return date(int(match.group(1)), int(match.group(2)), int(match.group(3)))
    except ValueError:
        return None


def load_activity_names(site_root):
    path = site_root / "resources" / "core.js"
    if not path.is_file():
        return []
    try:
        text = path.read_text(encoding="utf-8")
        start = text.index("] = ") + 4
        body = text[start:].strip().rstrip(";")
        data = json.loads(body)
        activities = []
        for row in data.get("core", []):
            if not row.get("id"):
                continue
            try:
                display = int(row.get("display", 1))
            except (TypeError, ValueError):
                display = 1
            if display == 0:
                continue
            activities.append(
                (
                    row.get("id", ""),
                    row.get("name", row.get("id", "")),
                    parse_release_date(row.get("releaseDate")),
                    display,
                )
            )
        return activities
    except Exception:
        return []


class Toolbox(tk.Tk):
    def __init__(self):
        super().__init__()
        self.title("FGSteam 工具箱")
        self.geometry("1040x720")
        self.minsize(880, 600)
        self.configure(bg=BG)
        self.site_root = tk.StringVar(value=r"C:\Users\Hachi\Documents\fgexpig")
        self.data_root = tk.StringVar(value=r"C:\Users\Hachi\Documents\fgsteam\dev")
        self.github_message = tk.StringVar()
        self.activity_id = tk.StringVar()
        self.auto_manifest = tk.BooleanVar(value=True)
        self.status_labels = {}
        self.editors = {}
        self._emoji_cache = None
        self._emoji_photos = {}
        self._configure_style()
        self._build_pages()
        self._refresh_activities()

    def _configure_style(self):
        style = ttk.Style(self)
        try:
            style.theme_use("clam")
        except tk.TclError:
            pass
        style.configure(".", background=BG, foreground=TEXT, fieldbackground=SURFACE_ALT, bordercolor=BORDER)
        style.configure("TNotebook", background=BG, borderwidth=0, tabmargins=(12, 10, 12, 0))
        style.configure("TNotebook.Tab", background=SURFACE, foreground=MUTED, padding=(14, 6), borderwidth=0)
        style.map(
            "TNotebook.Tab",
            background=[("selected", ACCENT)],
            foreground=[("selected", "#FFFFFF")],
            padding=[("selected", (28, 14))],
        )
        style.configure("TFrame", background=BG)
        style.configure("Card.TFrame", background=SURFACE)
        style.configure("TLabel", background=BG, foreground=TEXT)
        style.configure("Card.TLabel", background=SURFACE, foreground=TEXT)
        style.configure("Muted.TLabel", background=BG, foreground=MUTED)
        style.configure("CardMuted.TLabel", background=SURFACE, foreground=MUTED)
        style.configure("Title.TLabel", background=BG, foreground=TEXT, font=("Microsoft YaHei UI", 15, "bold"))
        style.configure("TButton", background=SURFACE_ALT, foreground=TEXT, bordercolor=BORDER, padding=(14, 7))
        style.map("TButton", background=[("active", "#35404B")])
        style.configure("Accent.TButton", background=ACCENT, foreground="#FFFFFF")
        style.map("Accent.TButton", background=[("active", "#3A77D8")])
        style.configure("TEntry", fieldbackground=SURFACE_ALT, foreground=TEXT, insertcolor=TEXT, bordercolor=BORDER)
        style.configure("TCombobox", fieldbackground=SURFACE_ALT, foreground=TEXT, arrowcolor=TEXT)
        style.map(
            "TCombobox",
            fieldbackground=[("readonly", SURFACE_ALT)],
            foreground=[("readonly", TEXT)],
            selectbackground=[("readonly", SURFACE_ALT)],
            selectforeground=[("readonly", TEXT)],
        )
        style.configure(
            "TCombobox*Listbox",
            background=SURFACE,
            foreground=TEXT,
            listboxbackground=SURFACE,
            selectbackground=ACCENT,
            selectforeground="#FFFFFF",
        )
        style.map(
            "TCombobox*Listbox",
            background=[("active", SURFACE_ALT), ("selected", ACCENT)],
            foreground=[("selected", "#FFFFFF")],
        )
        style.configure("TCheckbutton", background=BG, foreground=TEXT)
        style.map("TCheckbutton", background=[("active", BG)])
        style.configure("Treeview", background=SURFACE_ALT, fieldbackground=SURFACE_ALT, foreground=TEXT)

    def _build_pages(self):
        self._build_bottom_bar()
        notebook = ttk.Notebook(self)
        notebook.pack(fill="both", expand=True, padx=10, pady=(10, 0))
        self._build_task_page(notebook, "manifest", "重建清单", "运行 fgexpig-tools manifest", self._run_manifest)
        self._build_data_page(notebook, "global", "导入数据（全局）", GLOBAL_CARDS, False)
        self._build_data_page(notebook, "activity", "导入数据（活动）", ACTIVITY_CARDS, True)
        self._build_vip_page(notebook)
        self._build_emoji_check_page(notebook)
        self._build_task_page(notebook, "check", "翻译检查", "运行 fgexpig-tools check-i18n", self._run_check)
        self._build_github_page(notebook)

    def _build_task_page(self, notebook, key, title, description, action):
        frame = ttk.Frame(notebook)
        notebook.add(frame, text=title)
        ttk.Label(frame, text=title, style="Title.TLabel").pack(anchor="w", padx=22, pady=(22, 5))
        ttk.Label(frame, text=description, style="Muted.TLabel").pack(anchor="w", padx=22)
        ttk.Button(frame, text="开始执行", style="Accent.TButton", command=action).pack(anchor="w", padx=22, pady=16)
        self.status_labels[key] = self._status_row(frame, "状态：等待执行")
        self._build_output(frame, key)

    def _build_data_page(self, notebook, key, title, cards, activity_page):
        frame = ttk.Frame(notebook)
        notebook.add(frame, text=title)
        ttk.Label(frame, text=title, style="Title.TLabel").pack(anchor="w", padx=22, pady=(22, 5))
        ttk.Label(frame, text="编辑固定目录中的 TXT；关闭时可选择保存并生成 JS。", style="Muted.TLabel").pack(anchor="w", padx=22)
        if activity_page:
            row = ttk.Frame(frame)
            row.pack(fill="x", padx=22, pady=(10, 0))
            ttk.Label(row, text="活动").pack(side="left")
            self.activity_combo = ttk.Combobox(row, textvariable=self.activity_id, state="readonly", width=42)
            self.activity_combo.pack(side="left", padx=8)
            ttk.Button(row, text="刷新", command=self._refresh_activities).pack(side="left")
        ttk.Checkbutton(frame, text="导入成功后自动重建 desktop-manifest.json", variable=self.auto_manifest).pack(anchor="w", padx=22, pady=(8, 0))
        grid = ttk.Frame(frame)
        grid.pack(fill="x", padx=22, pady=14)
        for index, (kind, card_title, description) in enumerate(cards):
            card = ttk.Frame(grid, style="Card.TFrame")
            card.grid(row=index // 3, column=index % 3, sticky="nsew", padx=6, pady=6)
            grid.columnconfigure(index % 3, weight=1)
            ttk.Label(card, text=card_title, style="Card.TLabel").pack(anchor="w", padx=14, pady=(13, 2))
            ttk.Label(card, text=description, style="CardMuted.TLabel", wraplength=260, justify="left").pack(anchor="w", padx=14, pady=(0, 10))
            ttk.Button(card, text="编辑 TXT", command=lambda k=kind, a=activity_page: self._open_editor(k, a)).pack(anchor="w", padx=14, pady=(0, 14))
        self.status_labels[key] = self._status_row(frame, "状态：等待导入")
        self._build_output(frame, key)

    def _build_vip_page(self, notebook):
        frame = ttk.Frame(notebook)
        notebook.add(frame, text="导入数据（会员）")
        ttk.Label(frame, text="导入数据（会员）", style="Title.TLabel").pack(anchor="w", padx=22, pady=(22, 5))
        ttk.Label(
            frame,
            text="记录最近 3 个月的每日游玩局数：人名自动读取账户，单元格可直接编辑；会员等级使用上个月（最新完整月）。",
            style="Muted.TLabel",
        ).pack(anchor="w", padx=22)
        row = ttk.Frame(frame)
        row.pack(fill="x", padx=22, pady=(10, 0))
        ttk.Label(row, text="月份").pack(side="left")
        self.vip_month = tk.StringVar()
        self.vip_month_combo = ttk.Combobox(row, textvariable=self.vip_month, state="readonly", width=18)
        self.vip_month_combo.pack(side="left", padx=8)
        self.vip_month_combo.bind("<<ComboboxSelected>>", lambda _event: self._vip_month_changed())
        ttk.Button(row, text="读取 vip.js", command=self._load_vip).pack(side="left", padx=(8, 0))
        ttk.Button(row, text="保存 vip.js", style="Accent.TButton", command=self._save_vip).pack(side="left", padx=6)
        ttk.Checkbutton(frame, text="保存后自动重建 desktop-manifest.json", variable=self.auto_manifest).pack(anchor="w", padx=22, pady=(8, 0))
        table_frame = ttk.Frame(frame)
        table_frame.pack(fill="both", expand=True, padx=22, pady=12)
        self.vip_canvas = tk.Canvas(table_frame, bg=SURFACE_ALT, highlightthickness=0)
        scroll_y = ttk.Scrollbar(table_frame, orient="vertical", command=self.vip_canvas.yview)
        scroll_x = ttk.Scrollbar(table_frame, orient="horizontal", command=self.vip_canvas.xview)
        self.vip_canvas.configure(yscrollcommand=scroll_y.set, xscrollcommand=scroll_x.set)
        scroll_y.pack(side="right", fill="y")
        scroll_x.pack(side="bottom", fill="x")
        self.vip_canvas.pack(side="left", fill="both", expand=True)
        self.vip_grid_frame = ttk.Frame(self.vip_canvas, style="Card.TFrame")
        self.vip_window = self.vip_canvas.create_window((0, 0), window=self.vip_grid_frame, anchor="nw")
        self.vip_grid_frame.bind(
            "<Configure>",
            lambda _event: self.vip_canvas.configure(scrollregion=self.vip_canvas.bbox("all")),
        )
        self.vip_canvas.bind("<Configure>", lambda _event: self._vip_fit_width())
        self.vip_canvas.bind_all("<MouseWheel>", self._vip_scroll, add="+")
        self._vip_months = []
        self._vip_names = []
        self._vip_cells = {}
        self._vip_selected = ""
        self.status_labels["vip"] = self._status_row(frame, "状态：等待读取")
        self._build_output(frame, "vip")
        self._load_vip()

    def _vip_scroll(self, event):
        try:
            left = self.vip_canvas.winfo_rootx()
            top = self.vip_canvas.winfo_rooty()
            width = self.vip_canvas.winfo_width()
            height = self.vip_canvas.winfo_height()
        except tk.TclError:
            return None
        x, y = self.vip_canvas.winfo_pointerxy()
        if not (left <= x <= left + width and top <= y <= top + height):
            return None
        self.vip_canvas.yview_scroll(-1 if event.delta > 0 else 1, "units")
        return "break"

    def _vip_label(self, month_key):
        for month in self._vip_months:
            if month["month"] == month_key:
                return f"{month['month']}（{month['days']} 天）"
        return month_key

    def _vip_account_names(self, root):
        if root is None:
            return []
        path = root / "resources" / "account.js"
        if not path.is_file():
            return []
        try:
            text = path.read_text(encoding="utf-8")
        except Exception:
            return []
        marker = text.find("= {")
        if marker < 0:
            return []
        try:
            data = json.loads(text[marker + 2:].strip().rstrip(";"))
        except Exception:
            return []
        names = []
        for account in data.get("accounts") or []:
            if not isinstance(account, dict):
                continue
            nick = str(account.get("nick") or account.get("user") or "").strip()
            if nick and nick not in names:
                names.append(nick)
        return names

    def _load_vip(self):
        data = None
        try:
            root = self._project_root()
        except Exception:
            root = None
        if root is not None:
            path = root / "resources" / "vip.js"
            if path.is_file():
                try:
                    data = vip_data.parse_vip_js(path.read_text(encoding="utf-8"))
                except Exception:
                    data = None
        self._vip_months = vip_data.normalize_months(data)
        names = self._vip_account_names(root)
        for month in self._vip_months:
            for name in month["members"]:
                if name not in names:
                    names.append(name)
        self._vip_names = names
        labels = [f"{month['month']}（{month['days']} 天）" for month in self._vip_months]
        self.vip_month_combo.configure(values=labels)
        self._vip_selected = vip_data.default_month(self._vip_months)
        self.vip_month.set(self._vip_label(self._vip_selected))
        self._vip_render()
        self.status_labels["vip"].configure(text=f"状态：已读取 {len(names)} 人 · 最近 3 个月")

    def _vip_month_changed(self):
        selected = self.vip_month.get()
        key = selected.split("（")[0]
        if not key or key == self._vip_selected:
            return
        self._vip_harvest()
        self._vip_selected = key
        self._vip_render()

    def _vip_render(self):
        for child in self.vip_grid_frame.winfo_children():
            child.destroy()
        self._vip_cells = {}
        days, rows = vip_data.month_table(
            self._vip_months, self._vip_selected, self._vip_names
        )
        # 人名列按所有名字里最长的那个自适应，日期列均分表格剩余宽度。
        measure_font = tkfont.Font(family="Microsoft YaHei UI", size=10)
        longest = max((measure_font.measure(name) for name in self._vip_names), default=40)
        name_width = min(max(longest + 26, 56), 170)
        self.vip_grid_frame.grid_columnconfigure(0, weight=0, minsize=name_width)
        for day in range(1, days + 1):
            self.vip_grid_frame.grid_columnconfigure(day, weight=1, minsize=22)
        header_font = ("Microsoft YaHei UI", 9, "bold")
        name_font = ("Microsoft YaHei UI", 10)
        cell_font = ("Consolas", 10)
        corner = tk.Label(
            self.vip_grid_frame,
            text="人名",
            font=header_font,
            bg=SURFACE,
            fg=TEXT,
            relief="solid",
            bd=1,
        )
        corner.grid(row=0, column=0, sticky="nsew")
        for day in range(1, days + 1):
            head = tk.Label(
                self.vip_grid_frame,
                text=str(day),
                font=header_font,
                bg=SURFACE,
                fg=MUTED,
                relief="solid",
                bd=1,
                width=3,
            )
            head.grid(row=0, column=day, sticky="nsew")
        for row_index, (name, counts) in enumerate(rows, start=1):
            label = tk.Label(
                self.vip_grid_frame,
                text=name,
                font=name_font,
                bg=SURFACE_ALT,
                fg=TEXT,
                relief="solid",
                bd=1,
                anchor="w",
                padx=6,
            )
            label.grid(row=row_index, column=0, sticky="nsew")
            for day in range(1, days + 1):
                cell = tk.Entry(
                    self.vip_grid_frame,
                    width=3,
                    justify="center",
                    font=cell_font,
                    bg=SURFACE_ALT,
                    fg=TEXT,
                    insertbackground=TEXT,
                    relief="solid",
                    bd=1,
                    highlightthickness=0,
                )
                value = counts[day - 1]
                if value > 0:
                    cell.insert(0, str(value))
                cell.bind("<FocusOut>", self._vip_cell_focus_out)
                cell.grid(row=row_index, column=day, sticky="nsew")
                self._vip_cells[(name, day - 1)] = cell
        self.vip_grid_frame.update_idletasks()
        self._vip_fit_width()

    def _vip_fit_width(self):
        try:
            width = self.vip_canvas.winfo_width()
        except tk.TclError:
            return
        needed = self.vip_grid_frame.winfo_reqwidth()
        self.vip_canvas.itemconfigure(self.vip_window, width=max(width, needed))
        self.vip_canvas.configure(scrollregion=self.vip_canvas.bbox("all"))

    def _vip_cell_focus_out(self, event):
        """0 不显示数字：编辑完把 0/空值清空，大于 0 的规范成整数。"""
        cell = event.widget
        try:
            value = int(float(cell.get().strip() or 0))
        except ValueError:
            value = 0
        cell.delete(0, "end")
        if value > 0:
            cell.insert(0, str(value))

    def _vip_harvest(self):
        current = next(
            (month for month in self._vip_months if month["month"] == self._vip_selected),
            None,
        )
        if current is None:
            return
        days = current["days"]
        members = {}
        for name in self._vip_names:
            counts = [0] * days
            for day in range(days):
                cell = self._vip_cells.get((name, day))
                if cell is None:
                    continue
                try:
                    counts[day] = max(0, int(float(cell.get().strip() or 0)))
                except ValueError:
                    pass
            members[name] = counts
        current["members"] = members

    def _save_vip(self):
        self._vip_harvest()

        def work():
            root = self._project_root()
            fragment = vip_data.build_vip_fragment(self._vip_months)
            path = root / "resources" / "vip.js"
            toolbox_data.write_data_file(path, vip_data.VIP_RELATIVE, fragment)
            return (
                f"vip.js：{path}\n最近 3 个月 · {len(self._vip_names)} 人"
                + self._rebuild_after_write(root)
            )

        self._run_async(work, "vip", self.status_labels["vip"], "会员数据已保存")

    def _rebuild_after_write(self, root):
        """写数据后按需重建清单，并把新文件同步进客户端缓存。"""
        if not self.auto_manifest.get():
            return ""
        tools = find_tools_exe(root)
        if not tools:
            return "\n\n未找到 fgexpig-tools.exe，清单未重建。"
        code, output = run_hidden([str(tools), "manifest", "--root", str(root)], root)
        text = f"\n\n清单退出码：{code}\n{output}"
        if code == 0:
            text += "\n\n" + self._sync_cache(root)
        return text

    def _build_github_page(self, notebook):
        frame = ttk.Frame(notebook)
        notebook.add(frame, text="GitHub 发布")
        ttk.Label(frame, text="GitHub 发布", style="Title.TLabel").pack(anchor="w", padx=22, pady=(22, 5))
        ttk.Label(frame, text="依次执行 git add .、git commit、git push。", style="Muted.TLabel").pack(anchor="w", padx=22)
        row = ttk.Frame(frame)
        row.pack(fill="x", padx=22, pady=(12, 0))
        ttk.Label(row, text="提交信息").pack(side="left")
        ttk.Entry(row, textvariable=self.github_message).pack(side="left", fill="x", expand=True, padx=8)
        ttk.Button(frame, text="开始发布", style="Accent.TButton", command=self._run_github).pack(anchor="w", padx=22, pady=12)
        steps = ttk.Frame(frame)
        steps.pack(anchor="w", padx=22)
        self.github_labels = {}
        for key, label in (("add", "git add ."), ("commit", "git commit"), ("push", "git push")):
            item = ttk.Frame(steps)
            item.pack(fill="x", pady=4)
            icon = tk.Label(item, text="○", width=2, fg=PENDING, bg=BG, font=("Microsoft YaHei UI", 13, "bold"))
            icon.pack(side="left")
            ttk.Label(item, text=label).pack(side="left", padx=6)
            self.github_labels[key] = icon
        self.status_labels["github"] = self._status_row(frame, "状态：等待发布")
        self._build_output(frame, "github")

    def _build_bottom_bar(self):
        bar = ttk.Frame(self)
        bar.pack(side="bottom", fill="x", padx=12, pady=(4, 10))
        for label_text, var, command in (
            ("项目目录", self.site_root, self._choose_root),
            ("数据目录", self.data_root, self._choose_data_root),
        ):
            row = ttk.Frame(bar)
            row.pack(fill="x", pady=3)
            ttk.Label(row, text=label_text).pack(side="left")
            ttk.Entry(row, textvariable=var).pack(side="left", fill="x", expand=True, padx=8)
            ttk.Button(row, text="浏览", command=command).pack(side="left")

    def _build_output(self, parent, key):
        output = tk.Text(parent, bg=SURFACE_ALT, fg=TEXT, insertbackground=TEXT, relief="flat", wrap="word")
        output.pack(fill="both", expand=True, padx=22, pady=(8, 22))
        setattr(self, "_output_" + key, output)

    def _status_row(self, parent, text):
        label = ttk.Label(parent, text=text, style="Muted.TLabel")
        label.pack(anchor="w", padx=22)
        return label

    def _choose_root(self):
        path = filedialog.askdirectory(initialdir=self.site_root.get() or str(Path.home()))
        if path:
            self.site_root.set(Path(path).as_posix())
            self._emoji_cache = None
            self._emoji_photos = {}
            self._refresh_activities()

    def _choose_data_root(self):
        path = filedialog.askdirectory(initialdir=self.data_root.get() or str(Path.home()))
        if path:
            self.data_root.set(Path(path).as_posix())

    def _project_root(self):
        return Path(self.site_root.get()).resolve()

    def _refresh_activities(self):
        activities = load_activity_names(self._project_root())
        if not hasattr(self, "activity_combo"):
            return
        values = [f"{name} ({activity_id})" for activity_id, name, _, _ in activities]
        self.activity_combo["values"] = values
        if not values:
            self.activity_id.set("")
            return
        # 默认选中 display=11 的活动；有多个时取发行日期最新（无日期按更靠后）的一条。
        defaults = [
            index
            for index, (_, _, _, display) in enumerate(activities)
            if display == 11
        ]
        if defaults:
            selected_index = max(
                defaults,
                key=lambda index: (
                    activities[index][2] or date.min,
                    index,
                ),
            )
        else:
            today = date.today()
            upcoming = [
                (index, release)
                for index, (_, _, release, _) in enumerate(activities)
                if release is not None and release >= today
            ]
            released = [
                (index, release)
                for index, (_, _, release, _) in enumerate(activities)
                if release is not None
            ]
            if upcoming:
                selected_index = min(upcoming, key=lambda item: item[1])[0]
            elif released:
                selected_index = max(released, key=lambda item: item[1])[0]
            else:
                selected_index = 0
        self.activity_combo.current(selected_index)
        self.activity_id.set(values[selected_index])

    def _data_root(self):
        return Path(self.data_root.get()).resolve()

    def _selected_activity(self):
        value = self.activity_id.get()
        match = re.search(r"\(([^()]+)\)\s*$", value)
        return match.group(1) if match else value

    def _run_async(self, work, output_key, status_label, status_text):
        def thread():
            try:
                result = work()
                self.after(0, lambda: self._finish(result, output_key, status_label, status_text, True))
            except Exception as error:
                self.after(0, lambda: self._finish(str(error), output_key, status_label, status_text, False))

        status_label.configure(text="状态：正在执行…")
        threading.Thread(target=thread, daemon=True).start()

    def _append_output(self, key, text):
        widget = getattr(self, "_output_" + key, None)
        if widget is None:
            return
        widget.configure(state="normal")
        widget.insert("end", text)
        widget.see("end")

    def _finish(self, output, output_key, status_label, status_text, ok):
        widget = getattr(self, "_output_" + output_key, None)
        if widget:
            widget.configure(state="normal")
            widget.delete("1.0", "end")
            widget.insert("1.0", output)
            widget.configure(state="normal")
        status_label.configure(text=("状态：" + status_text) if ok else "状态：执行失败")

    def _build_emoji_check_page(self, notebook):
        frame = ttk.Frame(notebook)
        notebook.add(frame, text="表情检查")
        ttk.Label(frame, text="表情检查", style="Title.TLabel").pack(anchor="w", padx=22, pady=(22, 5))
        ttk.Label(frame, text="遍历所有活动热点数据，检查引用的表情包是否存在。", style="Muted.TLabel").pack(anchor="w", padx=22)
        ttk.Button(frame, text="开始检查", style="Accent.TButton", command=self._run_emoji_check).pack(anchor="w", padx=22, pady=16)
        self.status_labels["emoji"] = self._status_row(frame, "状态：等待检查")
        output = tk.Text(frame, bg=SURFACE_ALT, fg=TEXT, insertbackground=TEXT, relief="flat", wrap="word")
        output.pack(fill="both", expand=True, padx=22, pady=(8, 22))
        output.configure(state="disabled")
        self._output_emoji = output

    def _run_emoji_check(self):
        status = self.status_labels["emoji"]
        status.configure(text="状态：正在检查…")

        def thread():
            try:
                missing = toolbox_data.check_hotspot_emoji(self._project_root())
                self.after(0, lambda: self._show_emoji_result(missing))
            except Exception as error:
                self.after(0, lambda: self._show_emoji_result([], str(error)))

        threading.Thread(target=thread, daemon=True).start()

    def _show_emoji_result(self, missing, error=""):
        output = self._output_emoji
        output.configure(state="normal")
        output.delete("1.0", "end")
        output.tag_configure("missing", foreground=DANGER)
        output.tag_configure("success", foreground=SUCCESS)
        if error:
            output.insert("end", f"检查失败：{error}\n", "missing")
            self.status_labels["emoji"].configure(text="状态：检查失败")
        elif not missing:
            output.insert("end", "所有热点表情包引用均有效。\n", "success")
            self.status_labels["emoji"].configure(text="状态：检查完成")
        else:
            output.insert("end", f"缺少 {len(missing)} 个表情包：\n\n", "missing")
            for name, activities in missing:
                output.insert("end", f"缺少表情包：{name}\n", "missing")
                output.insert("end", f"  出现于：{'、'.join(activities)}\n\n", "missing")
            self.status_labels["emoji"].configure(text=f"状态：发现 {len(missing)} 个缺失项")
        output.configure(state="disabled")

    def _run_check(self):
        def work():
            root = self._project_root()
            tools = find_tools_exe(root)
            if not tools:
                return "未找到 fgexpig-tools.exe。请先运行 build/tools/build-rust-tools.bat。"
            code, output = run_hidden([str(tools), "check-i18n", "--root", str(root)], root)
            return f"退出码：{code}\n\n{output}"

        self._run_async(work, "check", self.status_labels["check"], "翻译检查完成")

    def _run_manifest(self):
        def work():
            root = self._project_root()
            tools = find_tools_exe(root)
            if not tools:
                return "未找到 fgexpig-tools.exe。请先运行 build/tools/build-rust-tools.bat。"
            code, output = run_hidden([str(tools), "manifest", "--root", str(root)], root)
            sync = ""
            if code == 0:
                sync = "\n\n" + self._sync_cache(root)
            return f"退出码：{code}\n\n{output}{sync}"

        self._run_async(work, "manifest", self.status_labels["manifest"], "清单重建完成")

    def _sync_cache(self, root):
        """清单重建后把新/变更文件自动复制进客户端缓存。"""
        try:
            _, summary = site_cache_sync.sync(root, quiet=True)
            return summary
        except Exception as error:
            return f"缓存同步失败：{error}"

    def _txt_path(self, kind, activity_page):
        name = TXT_FILE_NAMES[kind]
        if activity_page:
            activity = self._selected_activity()
            if not activity:
                raise ValueError("请先选择活动。")
            return self._data_root() / activity / name
        return self._data_root() / name

    def _emoji_names(self):
        if self._emoji_cache is not None:
            return self._emoji_cache
        folder = self._project_root() / "emoji"
        names = set()
        try:
            for path in folder.iterdir():
                if path.is_file() and path.suffix.lower() in {".webp", ".png", ".jpg", ".jpeg", ".gif"}:
                    names.add(path.stem)
        except Exception:
            names = set()
        self._emoji_cache = sorted(names)
        return self._emoji_cache

    def _open_editor(self, kind, activity_page):
        self._emoji_cache = None
        try:
            path = self._txt_path(kind, activity_page).resolve()
        except Exception as error:
            messagebox.showerror("无法打开编辑器", str(error))
            return
        existing = path in self.editors
        if existing:
            self.editors[path].lift()
            return

        created_new = not path.exists()
        try:
            path.parent.mkdir(parents=True, exist_ok=True)
            if created_new:
                path.write_text("", encoding="utf-8", newline="\r\n")
            content = toolbox_data.read_text(str(path))
        except Exception as error:
            messagebox.showerror("无法打开 TXT", str(error))
            return

        window = tk.Toplevel(self)
        window.title(f"编辑 TXT - {path.name}")
        window.geometry("1120x680")
        window.configure(bg=BG)
        ttk.Label(window, text=str(path), style="Muted.TLabel").pack(anchor="w", padx=10, pady=(8, 2))
        columns = ttk.Frame(window)
        columns.pack(fill="both", expand=True, padx=10, pady=(0, 10))
        left = ttk.Frame(columns)
        left.pack(side="left", fill="both", expand=True)
        right = ttk.Frame(columns, width=290)
        right.pack(side="right", fill="y")
        right.pack_propagate(False)
        ttk.Label(right, text="表情包预览", style="Muted.TLabel").pack(anchor="w", padx=8, pady=(0, 5))
        completion_view = tk.Text(
            right,
            bg=SURFACE,
            fg=TEXT,
            insertbackground=TEXT,
            relief="flat",
            wrap="none",
            takefocus=False,
            font=("Microsoft YaHei UI", 10),
        )
        completion_view.pack(fill="both", expand=True)
        completion_view.configure(state="disabled")
        editor = tk.Text(
            left,
            bg=SURFACE_ALT,
            fg=TEXT,
            insertbackground=TEXT,
            selectbackground=ACCENT,
            relief="flat",
            wrap="none",
            undo=True,
            font=("Microsoft YaHei UI", 11),
        )
        scrollbar = ttk.Scrollbar(left, command=editor.yview)
        xscrollbar = ttk.Scrollbar(left, command=editor.xview, orient="horizontal")
        editor.configure(yscrollcommand=scrollbar.set, xscrollcommand=xscrollbar.set)
        scrollbar.pack(side="right", fill="y")
        xscrollbar.pack(side="bottom", fill="x")
        editor.pack(side="left", fill="both", expand=True)
        editor.insert("1.0", content)
        editor.edit_modified(False)
        editor.tag_configure("emoji_hide", font=("Segoe UI Emoji", 1), foreground=BG)
        self.editors[path] = window
        window._completion_state = {"visible": False, "names": [], "query": None, "start": None, "selected": 0, "dismissed": False}
        window._completion_view = completion_view
        window._inline_job = 0
        window._inline_marks = []

        def close():
            self._hide_completion(window)
            save = messagebox.askyesno(
                "保存 TXT",
                "是否保存 TXT 并生成对应 JS？\n\n选择“否”将不保存 TXT，也不生成 JS。",
                parent=window,
            )
            if not save:
                if created_new:
                    try:
                        path.unlink(missing_ok=True)
                    except Exception:
                        pass
                self.editors.pop(path, None)
                window.destroy()
                return
            try:
                text = editor.get("1.0", "end-1c").replace("\ufffc", "")
                text = text.replace("\r\n", "\n").replace("\r", "\n")
                path.write_text(text, encoding="utf-8", newline="\r\n")
                report = self._generate_from_text(kind, activity_page, text)
                self._report_data(activity_page, f"{path.name} -> JS 已生成", report)
                self.editors.pop(path, None)
                window.destroy()
            except Exception as error:
                messagebox.showerror("保存失败", str(error), parent=window)

        window.protocol("WM_DELETE_WINDOW", close)
        editor.bind("<KeyRelease>", lambda event: self._update_completion(window, editor, event), add="+")
        editor.bind("<ButtonRelease-1>", lambda event: self._update_completion(window, editor, event), add="+")
        editor.bind("<KeyRelease>", lambda event: self._schedule_inline(window, editor), add="+")
        editor.bind("<ButtonRelease-1>", lambda event: self._schedule_inline(window, editor), add="+")
        editor.bind("<Up>", lambda event: self._move_completion(window, editor, -1), add="+")
        editor.bind("<Down>", lambda event: self._move_completion(window, editor, 1), add="+")
        editor.bind("<Return>", lambda event: self._accept_completion(window, editor), add="+")
        editor.bind("<Tab>", lambda event: self._accept_completion(window, editor), add="+")
        editor.bind("<Escape>", lambda event: self._hide_completion(window), add="+")
        editor.focus_set()
        window._editor = editor
        window._txt_path_value = path
        self._schedule_inline(window, editor)

    def _emoji_photo(self, name, size=72):
        if ImageTk is None:
            return None
        name = str(name)
        cached = self._emoji_photos.get((name, size))
        if cached is not None:
            return cached
        path = self._project_root() / "emoji" / f"{name}.webp"
        if not path.is_file():
            return None
        try:
            with Image.open(path) as source:
                image = source.convert("RGBA")
            image.thumbnail((size, size), Image.Resampling.LANCZOS)
            photo = ImageTk.PhotoImage(image, master=self)
            self._emoji_photos[(name, size)] = photo
            return photo
        except Exception:
            return None

    def _schedule_inline(self, window, editor):
        pending = getattr(window, "_inline_job", 0)
        if pending:
            try:
                self.after_cancel(pending)
            except Exception:
                pass
        window._inline_job = self.after(180, lambda: self._refresh_inline(window, editor))

    def _refresh_inline(self, window, editor):
        window._inline_job = 0
        if not window.winfo_exists() or not editor.winfo_exists():
            return
        try:
            editor.tag_remove("emoji_hide", "1.0", "end")
        except tk.TclError:
            pass
        editor.mark_set("inline_cursor", "insert")
        editor.mark_gravity("inline_cursor", "right")
        for start, end in getattr(window, "_inline_marks", []):
            try:
                editor.delete(start, end)
                editor.mark_unset(start)
                editor.mark_unset(end)
            except tk.TclError:
                pass
        window._inline_marks = []
        if ImageTk is None:
            editor.mark_set("insert", "inline_cursor")
            editor.mark_unset("inline_cursor")
            return
        names_lower = {str(name).lower(): name for name in self._emoji_names()}
        skip = toolbox_data.EMOJI_FORMAT_ESCAPES
        last_line = int(editor.index("end-1c").split(".")[0])
        counter = [0]

        def embed(index_str, photo, padx=0, pady=1, align="bottom"):
            start = f"iem_a{counter[0]}"
            end = f"iem_b{counter[0]}"
            counter[0] += 1
            editor.mark_set(start, index_str)
            editor.mark_gravity(start, "left")
            editor.image_create(index_str, image=photo, align=align, padx=padx, pady=pady)
            # 必须相对 start 标记取后一位；用原始 index_str 在行尾会把换行一起圈进来，
            # 下次刷新删除内联图时会连带删掉换行，表现为点击一次少一行。
            editor.mark_set(end, f"{start} + 1 char")
            editor.mark_gravity(end, "right")
            window._inline_marks.append((start, end))

        for line in range(last_line, 0, -1):
            text = editor.get(f"{line}.0", f"{line}.end")
            for match in reversed(list(EMOJI_CLUSTER.finditer(text))):
                photo = self._render_emoji_image(match.group(0))
                if photo is None:
                    continue
                start = match.start()
                embed(f"{line}.{start}", photo, align="baseline")
                editor.tag_add("emoji_hide", f"{line}.{start + 1}", f"{line}.{start + 1 + len(match.group(0))}")
            found = []
            for token in re.findall(r"\\([^\s\\]+)", text):
                key = token.lower()
                if key in skip:
                    continue
                name = names_lower.get(key)
                if name:
                    found.append(name)
                if len(found) >= 8:
                    break
            for name in found:
                photo = self._emoji_photo(name, size=100)
                if photo is None:
                    continue
                embed(f"{line}.end", photo, padx=6, pady=2)
        editor.mark_set("insert", "inline_cursor")
        editor.mark_unset("inline_cursor")

    def _emoji_font(self, px):
        cache = getattr(self, "_emoji_font_cache", None)
        if cache is None:
            cache = self._emoji_font_cache = {}
        if px in cache:
            return cache[px] or None
        font = False
        if ImageFont is not None:
            try:
                font = ImageFont.truetype(EMOJI_FONT_PATH, int(px * 0.95))
            except Exception:
                font = False
        cache[px] = font
        return font or None

    def _render_emoji_image(self, text, px=24):
        key = ("glyph", text, px)
        cached = self._emoji_photos.get(key, "miss")
        if cached == "miss":
            pass
        elif cached is False:
            return None
        else:
            return cached
        font = self._emoji_font(px)
        if font is None or Image is None or ImageDraw is None:
            self._emoji_photos[key] = False
            return None
        try:
            canvas = Image.new("RGBA", (px * 3, px * 3), (0, 0, 0, 0))
            ImageDraw.Draw(canvas).text((px, px), text, font=font, embedded_color=True)
            box = canvas.getbbox()
            if not box:
                self._emoji_photos[key] = False
                return None
            canvas = canvas.crop(box)
            canvas.thumbnail((px, px), Image.Resampling.LANCZOS)
            photo = ImageTk.PhotoImage(canvas, master=self)
        except Exception:
            self._emoji_photos[key] = False
            return None
        self._emoji_photos[key] = photo
        return photo

    def _generate_from_text(self, kind, activity_page, text):
        root = self._project_root()
        activity = self._selected_activity() if activity_page else ""
        relative, fragment = toolbox_data.build_fragment(kind, activity, text)
        if not toolbox_data.has_data(kind, fragment):
            raise ValueError("未解析到有效数据")
        target = root / relative
        toolbox_data.write_data_file(target, relative, fragment)
        manifest = ""
        if self.auto_manifest.get():
            manifest = self._rebuild_after_write(root)
        return f"TXT：{self._txt_path(kind, activity_page)}\nJS：{target}{manifest}"

    def _report_data(self, activity_page, status_text, output_text):
        key = "activity" if activity_page else "global"
        self.status_labels[key].configure(text=f"状态：{status_text}")
        widget = getattr(self, "_output_" + key, None)
        if widget:
            widget.delete("1.0", "end")
            widget.insert("1.0", output_text)

    def _update_completion(self, window, editor, event=None):
        state = window._completion_state
        try:
            line = editor.get("insert linestart", "insert lineend")
            column = len(editor.get("insert linestart", "insert"))
            prefix = line[:column].replace("\ufffc", "")
        except tk.TclError:
            self._hide_completion(window)
            return
        match = re.search(r"(?:\\|、、)([^\s\\、]*)$", prefix)
        if state.get("dismissed"):
            if not match:
                self._hide_completion(window)
                return
            character = getattr(event, "char", "")
            fresh_trigger = (
                (character == "\\" and match.group(0) == "\\")
                or (character == "、" and match.group(0) == "、、")
            )
            if not fresh_trigger:
                return
            state["dismissed"] = False
        if not match:
            self._hide_completion(window)
            return
        query = match.group(1).lower()
        if state.get("visible") and state.get("query") == query and state.get("names"):
            self._select_completion(window, state.get("selected", 0))
            return
        names = []
        for name in self._emoji_names():
            value = str(name)
            lowered = value.lower()
            if lowered.startswith(query):
                names.append((0, value))
            elif query in lowered:
                names.append((1, value))
        names.sort(key=lambda item: item[0])
        names = [value for _, value in names][:100]
        if not names:
            self._hide_completion(window)
            return
        state.update({
            "visible": True,
            "names": names,
            "query": query,
            "start": f"insert - {len(match.group(0))} chars",
            "selected": 0,
            "dismissed": False,
        })
        self._populate_completion(window, editor, names)
        self._select_completion(window, 0)

    def _populate_completion(self, window, editor, names):
        view = window._completion_view
        view.configure(state="normal")
        view.delete("1.0", "end")
        view.tag_configure("selected", background=ACCENT, foreground="#FFFFFF")
        for index, name in enumerate(names):
            tag = f"emoji-row-{index}"
            start = view.index("end-1c")
            photo = self._emoji_photo(name)
            if photo is not None:
                view.image_create("end", image=photo, padx=6, pady=6)
            view.insert("end", "  " + str(name))
            end = view.index("end-1c")
            view.insert("end", "\n\n")
            view.tag_add(tag, start, end)
            view.tag_bind(tag, "<Button-1>", lambda event, selected=index: self._select_completion(window, selected))
            view.tag_bind(tag, "<Double-Button-1>", lambda event, selected=index: self._accept_completion(window, editor, selected))
        view.configure(state="disabled")

    def _select_completion(self, window, index):
        state = window._completion_state
        if not state.get("visible") or not state.get("names"):
            return
        index = max(0, min(len(state["names"]) - 1, index))
        state["selected"] = index
        view = window._completion_view
        view.configure(state="normal")
        view.tag_remove("selected", "1.0", "end")
        tag = f"emoji-row-{index}"
        view.tag_add("selected", f"{tag}.first", f"{tag}.last")
        view.configure(state="disabled")
        view.see(f"{tag}.first")

    def _move_completion(self, window, editor, direction):
        state = window._completion_state
        if not state.get("visible") or not state.get("names"):
            return None
        self._select_completion(window, state.get("selected", 0) + direction)
        return "break"

    def _accept_completion(self, window, editor, index=None):
        state = window._completion_state
        if not state.get("visible") or not state.get("names"):
            return None
        selected = state.get("selected", 0) if index is None else index
        name = state["names"][selected]
        replacement = "\\" + str(name)
        editor.delete(state["start"], "insert")
        editor.insert("insert", replacement)
        editor.mark_set("insert", f"insert + {len(replacement)} chars")
        self._hide_completion(window, dismissed=True)
        editor.focus_set()
        return "break"

    def _hide_completion(self, window, dismissed=False):
        view = getattr(window, "_completion_view", None)
        if view is not None and view.winfo_exists():
            view.configure(state="normal")
            view.delete("1.0", "end")
            view.configure(state="disabled")
        window._completion_state = {
            "visible": False,
            "names": [],
            "query": None,
            "start": None,
            "selected": 0,
            "dismissed": dismissed,
        }

    def _set_github_icon(self, key, ok):
        icon = self.github_labels[key]
        icon.configure(text="✓" if ok else "×", fg=SUCCESS if ok else DANGER)

    def _run_github(self):
        root = self._project_root()
        message = self.github_message.get().strip() or datetime.now().strftime("%Y%m%d%H%M")
        for key in self.github_labels:
            self.github_labels[key].configure(text="○", fg=PENDING)
        self.status_labels["github"].configure(text="状态：正在发布…")
        widget = getattr(self, "_output_github", None)
        if widget is not None:
            widget.configure(state="normal")
            widget.delete("1.0", "end")

        def work():
            log = []

            def emit(text):
                log.append(text)
                self.after(0, lambda chunk=text: self._append_output("github", chunk))

            commands = [
                ("add", ["git", "add", "."]),
                ("commit", ["git", "commit", "-m", message]),
                ("push", ["git", "push"]),
            ]
            for key, command in commands:
                emit(f"$ {' '.join(command)}\n")
                code, output = run_streaming(command, root, emit)
                if code != 0 and key == "commit" and (
                    "nothing to commit" in output.lower()
                    or "无文件要提交" in output
                    or "working tree clean" in output.lower()
                ):
                    # 没有新改动不属于错误，继续推送已有提交。
                    code = 0
                if not output.endswith("\n"):
                    emit("\n")
                emit(f"退出码：{code}\n\n")
                self.after(0, lambda k=key, ok=code == 0: self._set_github_icon(k, ok))
                if code != 0:
                    raise RuntimeError("".join(log))
            return "".join(log)

        self._run_async(work, "github", self.status_labels["github"], "发布完成")


if __name__ == "__main__":
    Toolbox().mainloop()
