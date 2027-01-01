-- a TapTap login approved on its page, as the site's is (web/src/taptap.ts): its sdk's app may refuse phigros++, signed
-- with another key. no hook goes in this file, the ios patch isn't told of its classes (HOOKED in the Makefile)

local Http, Encoding = CS.System.Net.Http, CS.System.Text.Encoding
local json, ui = phigrospp.json, phigrospp.ui

local CLIENT, KEY = "rAK3FfdieFob2Nn8Am", "Qr9AEqtuoSVS3zeD6iVbM4ZC0AtkJcQ89tywVyi0" -- the game's own
local LOGIN = "https://accounts.tapapis.cn/oauth2/v1/%s?platform=unity&client_id=" .. CLIENT
local CODE = LOGIN:format("device/code") .. "&response_type=device_code&scope=public_profile&version=2.1"
local TOKEN = LOGIN:format("token") .. "&grant_type=device_token&secret_type=hmac-sha-1&version=1.0&code="
local HOST, PROFILE = "open.tapapis.cn", "/account/profile/v1?client_id=" .. CLIENT
local USERS = "https://rak3ffdi.cloud.tds1.tapapis.cn/1.1/users"
local AUTH = { "kid", "access_token", "token_type", "mac_key", "mac_algorithm", "openid", "unionid", "name", "avatar" }
local WAITING = { authorization_pending = true, authorization_waiting = true } -- not scanned, not approved yet
local UNREACHED = "unreached" -- why there's no token when an answer has nothing of TapTap's

local client

-- the json answered, nil when the server couldn't be reached. unity's requests have no headers here, .NET's do
local function ask(method, url, headers, body)
  client = client or Http.HttpClient()
  local request = Http.HttpRequestMessage()
  request.Method, request.RequestUri = Http.HttpMethod[method], CS.System.Uri(url)
  for name, value in pairs(headers or {}) do request.Headers:Add(name, value) end
  if body then request.Content = Http.StringContent(json.encode(body), Encoding.UTF8, "application/json") end
  local response = phigrospp.await(client:SendAsync(request, 0)) -- ResponseContentRead
  if response and response.StatusCode < 500 then
    return json.decode(phigrospp.await(response.Content:ReadAsStringAsync()))
  end
end

-- TapTap's MAC signature of a GET of the profile
local function signature(token)
  local time, nonce = os.time(), math.random(1 << 31)
  local text = ("%d\n%d\nGET\n%s\n%s\n443\n\n"):format(time, nonce, PROFILE, HOST)
  local mac = CS.System.Security.Cryptography.HMACSHA1(il2cpp.bytes(token.mac_key)):ComputeHash(il2cpp.bytes(text))
  return ('MAC id="%s",ts="%d",nonce="%d",mac="%s"'):format(token.kid, time, nonce, phigrospp.base64(il2cpp.unbytes(mac)))
end

-- the token once the player approved the code, or why there's none, nothing when they cancel
local function approval(code)
  local token, refused, over
  local dialog = { title = "Log in with TapTap", yes = "Open the page again", no = "Cancel",
    message = "Approve the login on the page that opened, with the account you play Phigros with, then come back here." }
  coroutine.wrap(function()
    while not over do
      phigrospp.wait(function(back) after(code.interval, back) end)
      local answer = not over and ask("Post", TOKEN .. code.device_code)
      local data = answer and (answer.data or { error = UNREACHED })
      if data and not over and not WAITING[data.error] then
        over, refused = true, data.error
        token = not refused and data
        dialog.close()
      end
    end
  end)()
  phigrospp.open(code.qrcode_url)
  while not over do
    local again = ui.confirm(dialog)
    if again then phigrospp.open(code.qrcode_url) elseif again == false then over = true end
  end
  return token, refused
end

local function failed(title, message) ui.confirm({ title = title, message = message, yes = "OK", no = false }) end

-- the user logged in, nil when it failed or the player canceled, from a coroutine
return function()
  if CS.TapSDKWrapper.LoggedIn then return CS.TapSDKWrapper.User end
  local code = ask("Post", CODE)
  local token, refused = nil, UNREACHED
  if code and code.data and code.data.device_code then token, refused = approval(code.data) end
  if refused == UNREACHED then return failed("Couldn't reach TapTap", "Check your connection and try again.") end
  if refused == "access_denied" then return failed("The login was declined", "It was declined on TapTap's page.") end
  if refused then return failed("The login expired", "It wasn't approved in time. Try again.") end
  if not token then return end
  local profile = ask("Get", "https://" .. HOST .. PROFILE, { Authorization = signature(token) })
  local auth = {}
  for _, field in ipairs(AUTH) do auth[field] = token[field] or profile and profile.data and profile.data[field] end
  local account = auth.openid and ask("Post", USERS, { ["X-LC-Id"] = CLIENT, ["X-LC-Key"] = KEY },
    { authData = { taptap = auth } })
  local user = account and account.sessionToken
    and phigrospp.await(CS.TapTap.Bootstrap.TDSUser.BecomeWithSessionToken(account.sessionToken))
  if not user then return failed("Couldn't log in with TapTap", "TapTap refused the login. Try again.") end
  CS.TapSDKWrapper.User = user
  return user
end
