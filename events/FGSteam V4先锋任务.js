/* FGSteam V4先锋任务 · 原生活动数据（events/<活动名>.js）
 * 主体为严格 JSON，客户端只解析不执行；时间统一北京时间 04:00 业务日。
 */
window.FG_EVENT_CONFIG = {
  "name": "FGSteam V4先锋任务",
  "template": "task",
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
  "tasks": [
    "登录过FGSteam V4",
    "在一百日大促期间购物",
    "签到3天以上",
    "提交1条测评"
  ],
  "timeline": [
    { "label": "活动开始", "start": "2026-12-08", "end": "2026-12-08", "link": "" },
    { "label": "活动结束", "start": "2026-12-15", "end": "2026-12-15", "link": "" }
  ],
  "rewards": {
    "titles": ["FGSteam先锋者I~IV"]
  }
};
