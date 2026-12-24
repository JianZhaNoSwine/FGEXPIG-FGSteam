/* 圣诞礼物 · 原生活动数据（events/<活动名>.js）
 * 主体为严格 JSON，客户端只解析不执行；时间统一北京时间 04:00 业务日。
 * 只有奖励卡，纯展示不可点击，奖励由管理员手动发放。
 */
window.FG_EVENT_CONFIG = {
  "name": "圣诞礼物",
  "template": "email",
  "theme": {
    "page-bg": "#000000",
    "shade": "rgba(0,0,0,0.18)",
    "theme": "#ff9ec7",
    "text-light": "#ffd2e6",
    "text-dark": "#9c2e5c",
    "black": "#000000",
    "white": "#ffffff",
    "secondary": "rgba(255,255,255,0.75)",
    "card-bg": "rgba(255,158,199,.72)",
    "card-border": "rgba(255,158,199,.9)"
  },
  "rewards": [
    ["邮件奖励", "12 猪石"],
    ["邮件奖励", "240 猪币"],
    ["邮件奖励", "2500 猪片"]
  ],
  "timeline": [
    { "label": "活动开始", "start": "2026-12-24", "end": "2026-12-24", "link": "" },
    { "label": "活动结束", "start": "2026-12-31", "end": "2026-12-31", "link": "" }
  ]
};
