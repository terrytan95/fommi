package main

// Language changes run on the window thread. The operating system still owns
// the language of its own authentication and permission dialogs.
var language string
var systemLanguage uint16
var languageIDs = []string{"", "zh-Hans", "zh-Hant", "en"}

func preferredLanguage(chosen string, system uint16) string {
	switch chosen {
	case "en", "zh-Hans", "zh-Hant":
		return chosen
	}
	switch system {
	case 0x0404, 0x0c04, 0x1404, 0x7c04:
		return "zh-Hant"
	}
	if system&0x03ff == 4 {
		return "zh-Hans"
	}
	return "en"
}

func tr(key string) string {
	item, found := labels[key]
	if !found {
		return key
	}
	switch language {
	case "zh-Hans":
		return item[0]
	case "zh-Hant":
		return item[1]
	}
	return key
}

var labels = map[string][2]string{
	"Cannot open protected local data. Check for another running copy. No data was replaced.": {"无法打开受保护的本地数据，请检查应用是否已运行。已保留原数据。", "無法開啟受保護的本機資料，請確認應用程式是否已在執行。已保留原資料。"},
	"Computers":                     {"电脑", "電腦"},
	"Name":                          {"名称", "名稱"},
	"Nickname":                      {"昵称", "暱稱"},
	"LAN or Tailscale addresses":    {"局域网或 Tailscale 地址", "區域網路或 Tailscale 位址"},
	"Save":                          {"保存", "儲存"},
	"Unpair":                        {"取消配对", "取消配對"},
	"Connect":                       {"连接", "連線"},
	"Resolution":                    {"分辨率", "解析度"},
	"Rate":                          {"帧率", "影格率"},
	"Send text":                     {"发送文本", "傳送文字"},
	"Click to focus · Esc releases": {"点击画面聚焦，按 Esc 释放", "按一下畫面聚焦，按 Esc 釋放"},
	"Choose a computer or save an address. A connection always requires approval.": {"选择电脑或保存地址。每次连接都需双方确认。", "選擇電腦或儲存位址。每次連線都需雙方確認。"},
	"Allow requests":                {"允许新连接", "允許新連線"},
	"Review request":                {"核对请求", "核對請求"},
	"Stop guest":                    {"停止共享", "停止分享"},
	"Sharing off · TCP 49271":       {"未开启共享 · TCP 49271", "未開啟分享 · TCP 49271"},
	"Open at sign-in":               {"登录时启动", "登入時啟動"},
	"Pair mobile":                   {"配对移动设备", "配對行動裝置"},
	"Unlock using Windows sign-in.": {"请通过 Windows 登录解锁。", "請透過 Windows 登入解鎖。"},
	"Auto":                          {"自动", "自動"},
	"Sharing disabled. Windows session notifications unavailable.":                      {"无法接收 Windows 会话通知，已禁用本机共享。", "無法接收 Windows 連線通知，已停用本機分享。"},
	"Media expired. Waiting for a new approval.":                                        {"画面已失效，等待重新确认。", "畫面已失效，等待重新確認。"},
	"End all sessions and quit?":                                                        {"结束全部会话并退出？", "中斷所有連線並結束 Fommi？"},
	"+ New computer":                                                                    {"＋ 添加电脑", "＋ 加入電腦"},
	"Enter a name and one to eight host names or IP addresses without ports.":           {"输入名称和 1 至 8 个主机名或 IP 地址，无需端口。", "輸入名稱和 1 至 8 個主機名稱或 IP 位址，無需連接埠。"},
	"Saved locally. Verify both fingerprints on connection.":                            {"已保存在本机。连接时请核对两行设备指纹。", "已儲存在本機。連線時請核對兩行裝置指紋。"},
	"Remove this host's saved fingerprint? Check both devices again before connecting.": {"移除此被控端的指纹？下次连接前请重新核实身份。", "移除此被控端的指紋？下次連線前請重新確認身分。"},
	"Cannot update protected data. Existing records were kept.":                         {"无法保存受保护数据，已保留原记录。", "無法儲存受保護資料，已保留原記錄。"},
	"Session ended.": {"会话已结束。", "連線已結束。"},
	"Certificate changed. Verify the host before unpairing.":                        {"证书已变化。请核实被控端身份后再取消配对。", "憑證已變化。請確認被控端身分後再取消配對。"},
	"Could not verify the device certificate.":                                      {"无法验证设备证书。", "無法驗證裝置憑證。"},
	"The request was declined or the host stopped sharing.":                         {"请求被拒绝或被控端已停止共享。", "請求被拒絕或被控端已停止分享。"},
	"The main display is unavailable.":                                              {"主显示器不可用。", "主顯示器不可用。"},
	"Unsupported picture settings. Try Auto.":                                       {"画质不受支持，请尝试自动。", "不支援此畫質，請試用「自動」。"},
	"Check the Fommi version on both devices.":                                      {"请检查两台设备的 Fommi 版本。", "請檢查兩台裝置的 Fommi 版本。"},
	"Connection failed. Check the address, route, access policy and host approval.": {"连接失败。请检查地址、路由、网络策略和被控端授权。", "連線失敗。請檢查位址、路由、網路策略和被控端授權。"},
	"Host\n%s\n\nController\n%s\n\nDoes every group match on both devices?":         {"被控端\n%s\n\n控制端\n%s\n\n两台设备上的每一组指纹都一致吗？", "被控端\n%s\n\n控制端\n%s\n\n兩台裝置上的每一組指紋都一致嗎？"},
	"Disconnect":                        {"断开", "中斷連線"},
	"No new requests":                   {"停止接收新连接", "停止接收新連線"},
	"Waiting for a request · TCP 49271": {"等待接入请求 · TCP 49271", "等待接入請求 · TCP 49271"},
	"Connecting…":                       {"正在连接…", "正在連線…"},
	"Check both devices":                {"核对双方设备", "核對雙方裝置"},
	"Waiting for the host…":             {"等待被控端批准…", "等待被控端核准…"},
	"View only":                         {"仅查看", "僅供檢視"},
	"Control allowed":                   {"允许操控", "允許操控"},
	"Measuring…":                        {"测量中…", "測量中…"},
	"%s   ·   %s   ·   %d × %d   ·   Limit %d fps   ·   %s": {"%s   ·   %s   ·   %d × %d   ·   上限 %d 帧/秒   ·   %s", "%s   ·   %s   ·   %d × %d   ·   上限 %d 影格/秒   ·   %s"},
	"Reconnecting · approval required":                      {"正在重连，需重新批准", "正在重新連線，需重新核准"},
	"Disconnected":                                          {"已断开", "已中斷連線"},
	"Listen on TCP 49271 for attended sharing? You must verify and approve each request. Stopping new requests keeps the current guest connected.": {"在 TCP 49271 端口接收共享请求？每次都需要你核对并批准。停止接收新请求后，现有访客仍保持连接。", "在 TCP 49271 連接埠接收分享請求？每次都需要你核對並核准。停止接收新請求後，現有訪客仍保持連線。"},
	"Cannot listen on port 49271.":                      {"无法监听端口 49271。", "無法監聽連接埠 49271。"},
	"Checking device…":                                  {"正在核对设备…", "正在核對裝置…"},
	"Sharing request · Verify both devices to continue": {"共享请求 · 请先核对双方设备", "分享請求 · 請先核對雙方裝置"},
	"Check the controller":                              {"核对控制端", "核對控制端"},
	"The guest will see the entire primary display.\n\nYes: allow keyboard and pointer control\nNo: view only\nCancel: decline sharing": {"对方将看到整个主显示器。\n\n是  允许键盘和指针操控\n否  仅查看\n取消  拒绝共享", "對方將看到整個主顯示器。\n\n是  允許鍵盤和指標操控\n否  僅供檢視\n取消  拒絕分享"},
	"Viewing approved": {"已允许查看", "已允許檢視"},
	"Control approved": {"已允许操控", "已允許操控"},
	"Ending session…":  {"正在结束会话…", "正在結束連線…"},
	"Join a local network or Tailscale and try again.":       {"请接入局域网或 Tailscale 后重试。", "請連上區域網路或 Tailscale 後再試一次。"},
	"Cannot start pairing on TCP 49272.":                     {"无法在 TCP 49272 端口启动配对。", "無法在 TCP 49272 連接埠啟動配對。"},
	"Close code":                                             {"关闭配对码", "關閉配對碼"},
	"Scan in Fommi within 2 min. No screen access.":          {"两分钟内用 Fommi 扫码，不授予屏幕权限。", "兩分鐘內用 Fommi 掃描 QR 碼，不授予螢幕權限。"},
	"Code used. Check the mobile device.":                    {"配对码已使用，请在移动设备上查看结果。", "配對碼已使用，請在行動裝置上檢視結果。"},
	"Pairing ended. Show a new code.":                        {"配对已结束，请重新生成配对码。", "配對已結束，請重新產生配對碼。"},
	"Cannot change this login item. Check Startup Apps.":     {"无法管理此登录项，请检查系统启动应用。", "無法管理此登入項目，請檢查系統啟動應用程式。"},
	"Windows manages startup at sign-in. Sharing stays off.": {"Windows 管理登录时启动。共享仍默认关闭。", "Windows 管理登入時啟動。分享仍預設關閉。"},
	"Language":      {"语言", "語言"},
	"Follow system": {"跟随系统", "跟隨系統"},
	"%d fps":        {"%d 帧/秒", "%d 影格/秒"},
	"%.1f fps":      {"%.1f 帧/秒", "%.1f 影格/秒"},
}
