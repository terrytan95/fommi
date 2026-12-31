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
	"Updates":                         {"更新", "更新"},
	"Updates and compatibility":       {"更新与兼容性", "更新與相容性"},
	"Version unavailable":             {"无法读取版本", "無法讀取版本"},
	"Version on GitHub":               {"在 GitHub 查看版本", "在 GitHub 查看版本"},
	"Update guide":                    {"更新指南", "更新指南"},
	"Couldn’t open the project page.": {"无法打开项目页面。", "無法開啟專案頁面。"},
	"Paste the version line from GitHub or enter the other device’s version to compare locally.": {"粘贴 GitHub 上的版本行，或输入另一台设备的版本号，在本机比较。", "貼上 GitHub 上的版本行，或輸入另一台裝置的版本號碼，在本機比對。"},
	"Version to compare":                        {"要比较的版本", "要比對的版本"},
	"Enter a version from 0.0.1 to 0.0.65535.":  {"请输入 0.0.1 至 0.0.65535 之间的版本号。", "請輸入 0.0.1 至 0.0.65535 之間的版本號碼。"},
	"The entered version is newer.":             {"输入的版本较新。", "輸入的版本較新。"},
	"Your version is newer. Avoid downgrading.": {"本机版本较新，建议保留当前版本。", "本機版本較新，建議保留目前版本。"},
	"The version numbers match.":                {"版本号相同。", "版本號碼相同。"},
	"Long-term trust with a pairing code requires 0.0.15 or later on both devices.":                                      {"用配对码建立长期信任时，两台设备都需要 0.0.15 或更高版本。", "用配對碼建立長期信任時，兩台裝置都需要 0.0.15 或更新版本。"},
	"When pairing for long-term trust with 0.0.15, compare both fingerprints.":                                           {"与 0.0.15 版本配对建立长期信任时，请核对两行指纹。", "與 0.0.15 版本配對建立長期信任時，請核對兩行指紋。"},
	"Versions alone can’t confirm compatibility. Follow the prompts on both devices.":                                    {"仅凭版本号无法确认兼容性，请按两台设备上的提示操作。", "僅憑版本號碼無法確認相容性，請依兩台裝置上的提示操作。"},
	"The private repository may require access. A newer version doesn’t guarantee a download. Use only approved builds.": {"查看私有仓库需要访问权限。新版本可能暂无安装包，请只使用获准的构建版本。", "查看私人儲存庫需要存取權限。新版本可能尚無安裝檔，請只使用經核准的建置版本。"},

	"Allow this trusted bridge for one session?": {"允许此受信任的桥接设备中继本次会话？", "允許此受信任的橋接裝置中繼本次連線？"},
	"Host":          {"被控端", "被控端"},
	"Controller":    {"控制端", "控制端"},
	"Reconnecting…": {"正在重连…", "正在重新連線…"},
	"This device can see and control the screen without asking again while sharing is on. Revoke access in Trusted devices.": {"共享开启时，这台设备以后可直接查看和控制屏幕。可在「受信任的设备」中撤销授权。", "共享開啟時，此裝置日後可直接檢視和控制螢幕。可在「受信任的裝置」撤銷授權。"},
	"Connection type":   {"连接方式", "連線方式"},
	"This session only": {"仅本次连接", "僅限本次連線"},
	"Long-term trust":   {"长期信任", "長期信任"},
	"Update Fommi on the computer or choose This session only.": {"请更新电脑上的 Fommi，或选择「仅本次连接」。", "請更新電腦上的 Fommi，或選擇「僅限本次連線」。"},
	"Trust this device?": {"信任这台设备？", "信任此裝置？"},
	"Trusted devices":    {"受信任的设备", "受信任的裝置"},
	"No trusted devices": {"暂无受信任的设备", "暫無受信任的裝置"},
	"While sharing is on, trusted devices can view the main display and use the keyboard and pointer without asking. End session keeps trust.": {"共享开启时，受信任的设备可直接查看主屏幕、操作键盘和指针。「结束会话」会保留信任。", "開啟共享時，受信任的裝置可直接檢視主螢幕、操作鍵盤和指標。「結束連線」會保留信任。"},
	"Revoke":     {"撤销信任", "撤銷信任"},
	"Revoke all": {"撤销全部信任", "撤銷所有信任"},
	"Trust may still be saved. Keep sharing off and try revoking again.":                                                            {"信任记录可能仍然有效。请保持共享关闭，再次尝试撤销。", "信任記錄可能仍然有效。請保持共享關閉，再次嘗試撤銷。"},
	"Revoke trust for this device and end its current session?":                                                                     {"撤销对这台设备的信任并结束其当前会话？", "撤銷對此裝置的信任並結束其目前的連線？"},
	"Revoke trust for all devices and end their current sessions?":                                                                  {"撤销对所有设备的信任并结束它们的当前会话？", "撤銷對所有裝置的信任並結束其目前的連線？"},
	"Long-term trust requires approval on the computer. Later connections skip approval.":                                           {"长期信任需在电脑上确认，以后可直接远控。", "長期信任需在電腦上確認，日後可直接遙控。"},
	"Could not save trust settings.":                                                                                                {"无法保存信任设置。", "無法儲存信任設定。"},
	"Listen on TCP 49271? Trusted devices can reconnect without approval. Stopping new requests keeps the current guest connected.": {"在 TCP 49271 端口接收共享请求？受信任的设备可直接重连。停止接收新请求后，现有访客仍保持连接。", "在 TCP 49271 連接埠接收分享要求？受信任的裝置可直接重新連線。停止接收新要求後，現有訪客仍保持連線。"},
	"Select a device to check Fommi. Trusted devices can reconnect without approval.":                                               {"选择设备以检查 Fommi。受信任的设备可免确认重连。", "選取裝置以檢查 Fommi。受信任的裝置可免確認重新連線。"},

	"This computer already has eight addresses. Remove one before pairing.": {"这台电脑已有八个地址。请先移除一个再配对。", "這部電腦已有八個位址。請先移除一個再配對。"},
	"Pairing code":            {"配对码", "配對碼"},
	"Nearby computers":        {"附近的电脑", "附近的電腦"},
	"Host name or IP address": {"主机名或 IP 地址", "主機名稱或 IP 位址"},
	"Six-digit code":          {"六位配对码", "六位配對碼"},
	"Pair and control":        {"配对并控制", "配對並控制"},
	"Enter the code shown on the host to start remote control.": {"输入目标电脑显示的六位码即可开始远控。", "輸入目標電腦顯示的六位碼即可開始遠端控制。"},
	"Show code and allow control":                               {"显示配对码并允许控制", "顯示配對碼並允許控制"},
	"Allow requests first.":                                     {"请先允许连接请求。", "請先允許連線要求。"},
	"Anyone with the code can control this PC once. It changes each minute and closes after five attempts or five minutes.": {"得到配对码的人可直接控制这台电脑一次。每分钟换码，尝试五次或经过五分钟后自动关闭。", "取得配對碼的人可直接控制此電腦一次。每分鐘換碼，嘗試五次或經過五分鐘後自動關閉。"},
	"Choose one computer and enter six digits.":    {"请选择一台电脑并输入六位数字。", "請選擇一部電腦並輸入六位數字。"},
	"%s  ·  %d s remaining":                        {"%s  ·  剩余 %d 秒", "%s  ·  剩餘 %d 秒"},
	"Choose a computer":                            {"选择电脑", "選擇電腦"},
	"Choose a computer or enter a pairing code.":   {"选择电脑或输入配对码。", "選擇電腦或輸入配對碼。"},
	"Invalid or expired pairing code.":             {"配对码错误或已过期。", "配對碼無效或已過期。"},
	"Refresh devices":                              {"刷新设备", "重新整理裝置"},
	"Unlink Tailscale":                             {"解除 Tailscale 绑定", "解除 Tailscale 綁定"},
	"Unlink Tailscale?":                            {"解除 Tailscale 绑定？", "解除 Tailscale 綁定？"},
	"Link current account":                         {"绑定当前账户", "綁定目前帳號"},
	"Open Tailscale":                               {"打开 Tailscale", "打開 Tailscale"},
	"All devices in a tailnet":                     {"Tailscale 网络中的全部设备", "Tailscale 網路中的所有裝置"},
	"Sign in to Tailscale":                         {"登录 Tailscale", "登入 Tailscale"},
	"Link device directory":                        {"绑定设备列表", "綁定裝置列表"},
	"Online":                                       {"在线", "線上"},
	"Offline":                                      {"离线", "離線"},
	"Status unknown":                               {"状态未知", "狀態未知"},
	"Check Fommi":                                  {"检查 Fommi", "檢查 Fommi"},
	"Request control":                              {"请求控制", "要求控制"},
	"Request view":                                 {"请求查看", "要求檢視"},
	"This device · Fommi installed":                {"本机 · 已安装 Fommi", "本機 · 已安裝 Fommi"},
	"Fommi unknown · Hosting unsupported":          {"Fommi 安装状态未知 · 不支持被控", "Fommi 安裝狀態未知 · 不支援被控"},
	"Fommi responded · Verify identity":            {"已检测到 Fommi · 身份待核对", "已偵測到 Fommi · 身分待核對"},
	"Computer busy · Try again later":              {"电脑正忙，稍后再试", "電腦忙碌中，請稍後再試"},
	"Fommi unconfirmed · Cannot request a session": {"未确认 Fommi · 暂时无法发起会话", "未確認 Fommi · 暫時無法發起連線"},
	"Status expired · Check again":                 {"状态已过期 · 请重新检查", "狀態已過期 · 請重新檢查"},
	"Fommi and remote control not checked":         {"尚未检查 Fommi 和远控可用性", "尚未檢查 Fommi 和遠端控制可用性"},
	"A non-response does not prove that Fommi is missing. Requesting a session adds new computers to your list.": {"没有响应不能证明未安装 Fommi。发起请求时会把新电脑加入列表。", "沒有回應無法證明未安裝 Fommi。發出要求時會將新電腦加入列表。"},
	"Client ID":     {"客户端 ID", "用戶端 ID"},
	"Client secret": {"客户端密钥", "用戶端密鑰"},
	"Could not load this directory. Check Tailscale, the account and the read-only credential.": {"无法载入列表，请检查 Tailscale、账户和只读凭据。", "無法載入列表，請檢查 Tailscale、帳號和唯讀憑證。"},
	"Done": {"完成", "完成"},
	"Full directory requires an OAuth client with only devices:core:read. Fommi saves it with Windows data protection.": {"完整列表需使用只有 devices:core:read 权限的 OAuth 客户端。凭据由 Windows 数据保护功能加密保存。", "完整列表需使用只有 devices:core:read 權限的 OAuth 用戶端。憑證以 Windows 資料保護功能加密儲存。"},
	"Network": {"网络", "網路"},
	"Only the selected device will be contacted.":                     {"只会联系选中的设备。", "只會聯絡選取的裝置。"},
	"Open the official Tailscale client and sign in.":                 {"请打开官方 Tailscale 客户端并登录。", "請打開官方 Tailscale 用戶端並登入。"},
	"Save or discard your edits before connecting.":                   {"请先保存或放弃当前编辑，再发起连接。", "請先儲存或捨棄目前的編輯，再發起連線。"},
	"Select a device to check Fommi. Each session requires approval.": {"选择设备以检查 Fommi，每次会话都需批准。", "選取裝置以檢查 Fommi，每次連線都需核准。"},
	"Tailscale":          {"Tailscale", "Tailscale"},
	"Visible on this PC": {"这台 PC 可见的设备", "這台電腦可見的裝置"},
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
	"End session":                   {"结束会话", "結束連線"},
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
	"Disconnected": {"已断开", "已中斷連線"},
	"Listen on TCP 49271? Approve requests individually or show a code for one control session. Stopping new requests keeps the current guest connected.": {"在 TCP 49271 端口接收共享请求？逐次批准请求，或显示配对码授权一次控制。停止接收新请求后，现有访客仍保持连接。", "在 TCP 49271 連接埠接收分享請求？逐次核准要求，或顯示配對碼授權一次控制。停止接收新請求後，現有訪客仍保持連線。"},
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
