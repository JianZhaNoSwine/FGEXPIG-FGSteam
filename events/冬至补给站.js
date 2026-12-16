/* 冬至补给站 · 原生活动数据（events/<活动名>.js）
 * 主体为严格 JSON，客户端只解析不执行；时间统一北京时间 04:00 业务日。
 * 只有奖励卡，纯展示不可点击，奖励由管理员手动发放。
 */
window.FG_EVENT_CONFIG = {
  "name": "冬至补给站",
  "template": "checkin",
  "theme": {
    "page-bg": "#000000",
    "shade": "rgba(0,0,0,0.18)",
    "theme": "#4aa8ff",
    "text-light": "#bfe0ff",
    "text-dark": "#0b4f8a",
    "black": "#000000",
    "white": "#ffffff",
    "secondary": "rgba(255,255,255,0.75)",
    "card-bg": "rgba(74,168,255,.72)",
    "card-border": "rgba(74,168,255,.9)"
  },
  "rewards": [
    ["第1天", "22 猪石"],
    ["第2天", "222 猪币"],
    ["第3天", "2222 猪片"]
  ],
  "timeline": [
    { "label": "活动开始", "start": "2026-12-16", "end": "2026-12-16", "link": "" },
    { "label": "活动结束", "start": "2026-12-23", "end": "2026-12-23", "link": "" }
  ]
};
