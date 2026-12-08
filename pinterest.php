<?php
/**
 * pinterest.php — Pinterest JSON proxy for J2ME clients (CLDC/MIDP devices).
 *
 * NOW WITH SESSION/LOGIN support:
 *   - login → Pinterest username/email + password
 *   - qrstart / qrpoll / qr → login by Pinterest QR code (no password/CAPTCHA)
 *   - logout → clears the account's session
 *   - me → returns the authenticated user's profile
 *   - home → the logged-in user's feed (pins from followed boards)
 *
 * Session handling:
 *   Sessions are keyed by an opaque 32-char token created by the server on
 *   login/qrstart and returned to the client as "t". The client sends it back
 *   as ?t=... (or the X-Pinterest-Session-Token header) on every request that
 *   needs the account. The proxy stores the Pinterest cookie jar in
 *   <tmp>/pinses/<sha256(token)>.json, so several accounts can be used from
 *   the same IP (important because the proxy is public) and the session
 *   survives mobile-network IP changes. Tokens are never derived from
 *   REMOTE_ADDR.
 *
 * Password login can be rate-limited by Pinterest when the proxy runs on a
 * datacenter IP. qrstart/qrpoll implement Pinterest's cross-device QR login:
 * the user confirms the login in the Pinterest app on their phone, so the
 * proxy never needs to solve a CAPTCHA or send the password.
 *
 * QR flow:
 *   GET ?op=qrstart
 *     → {"ok":1,"k":"qr","t":"<session token>","qr":{"token":"...","url":"https://www.pinterest.com/qr_code_login/..."}}
 *   GET ?op=qr&t=<session token>
 *     → the QR code as a small PNG (the client displays it)
 *   GET ?op=qrpoll&t=<session token>
 *     → {"ok":1,"k":"qr","qr":{"status":"unscanned|scanned|authenticated", ...}}
 *     → when authenticated, the proxy saves the cookies and answers like login:
 *       {"ok":1,"k":"login","t":"<session token>","u":{"us":"username"}}
 *
 * All existing ops (search, user, userpins, userboards, board, boardpins, pin)
 * continue to work ANONYMOUSLY — no cookies needed for those.
 *
 * The "related" op returns pins related to one pin. When logged in it uses
 * Pinterest's RelatedModulesResource; anonymously it falls back to a pin search
 * built from the supplied title/description, because that resource requires a
 * session and answers HTTP 412 otherwise.
 *
 * The "home" op uses the same internal resources as userpins but filtered
 * to the authenticated user's feed.
 *
 * Logged-in board management (all require ?t=...):
 *   - myboards      → the account's own boards (save picker / board manager)
 *   - boardsave     → repin a pin into a board (board_id + pin_id)
 *   - boardcreate   → create a real board (name + optional description/privacy)
 *   - boardedit     → rename/update a real board (board_id + name/description/privacy)
 *   - boarddelete   → delete a real board (board_id)
 *
 * Image serving still goes straight from i.pinimg.com; the client fetches
 * them through the generic proxy.php. Nothing is relayed through this server.
 */

header('Content-Type: application/json; charset=utf-8');
header('Cache-Control: no-store');

const PIN_UA = 'Mozilla/5.0 (Linux; Android 10) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36';
const PIN_APP_VERSION = 'd601c5e';
const PIN_CACHE_TTL = 600;   // seconds
const PIN_RATE_LIMIT = 90;   // requests per minute per client IP
const PIN_LOGIN_HANDLER = 'www/login/index.js';
const PIN_LOGIN_UI = 'login_page.login_form';
const PIN_QR_TTL = 300;      // seconds a QR token stays valid

// ---------------------------------------------------------------------------
// Small helpers

function pin_fail($msg, $http = 200) {
    http_response_code($http);
    echo json_encode(array('ok' => 0, 'e' => (string)$msg));
    exit;
}

function pin_rate_limit() {
    // Authenticated requests are limited per session token; anonymous ones per
    // IP. Keying logged-in traffic by IP would throttle every account behind a
    // shared NAT even though the proxy is public.
    $token = pin_request_token();
    $key = $token !== '' ? 't:' . $token : 'ip:' . ($_SERVER['REMOTE_ADDR'] ?? 'cli');
    $dir = sys_get_temp_dir() . '/pinrl';
    if (!is_dir($dir)) { @mkdir($dir, 0777, true); }
    $file = $dir . '/' . md5($key) . '.json';
    $now = time();
    $window = array();
    if (is_file($file)) {
        $window = json_decode(@file_get_contents($file), true);
        if (!is_array($window)) { $window = array(); }
    }
    $window = array_values(array_filter($window, function ($t) use ($now) { return $t > $now - 60; }));
    if (count($window) >= PIN_RATE_LIMIT) {
        header('Retry-After: 60');
        pin_fail('rate limited', 429);
    }
    $window[] = $now;
    @file_put_contents($file, json_encode($window));
}

function pin_cache_get($key) {
    $file = sys_get_temp_dir() . '/pincache/' . md5($key) . '.json';
    if (is_file($file) && (time() - filemtime($file)) < PIN_CACHE_TTL) {
        $data = @file_get_contents($file);
        if ($data !== false) { return $data; }
    }
    return null;
}

function pin_cache_put($key, $data) {
    $dir = sys_get_temp_dir() . '/pincache';
    if (!is_dir($dir)) { @mkdir($dir, 0777, true); }
    @file_put_contents($dir . '/' . md5($key) . '.json', $data);
}


function pin_guest_profile($msg) {
    return array('us' => 'guest', 'un' => 'Guest', 'ab' => $msg,
        'im' => '', 'fc' => 0, 'pc' => 0, 'bc' => 0);
}

// ---------------------------------------------------------------------------
// Per-account session state (cookie jar + username), keyed by a server token.

/**
 * Returns the session token sent by the client (?t=, POST field or header).
 * Empty when the request is anonymous. The token is generated by the server
 * and is not derived from the client IP, so it survives NAT/network changes
 * and lets one device keep several accounts.
 */
function pin_request_token() {
    if (isset($GLOBALS['pin_token'])) { return $GLOBALS['pin_token']; }
    $t = '';
    if (isset($_GET['t'])) {
        $t = (string)$_GET['t'];
    } elseif (isset($_POST['t'])) {
        $t = (string)$_POST['t'];
    } elseif (isset($_SERVER['HTTP_X_PINTEREST_SESSION_TOKEN'])) {
        $t = (string)$_SERVER['HTTP_X_PINTEREST_SESSION_TOKEN'];
    }
    $t = strtolower(preg_replace('/[^A-Fa-f0-9]/', '', $t));
    if (strlen($t) !== 32) { $t = ''; }
    $GLOBALS['pin_token'] = $t;
    return $t;
}

/** Overrides the token used by pin_state_* for this request (login/qrstart). */
function pin_set_token($token) {
    $GLOBALS['pin_token'] = strtolower((string)$token);
}

function pin_new_token() {
    return bin2hex(random_bytes(16));
}

function pin_state_dir() {
    // Persist sessions on the mounted dl volume so container redeploys don't log users out.
    $candidates = array('/app/dl/.pstate/pinses', sys_get_temp_dir() . '/pinses');
    foreach ($candidates as $d) {
        $parent = dirname($d);
        if (!is_dir($parent)) { continue; }
        if (!is_dir($d)) { @mkdir($d, 0700, true); @chmod($d, 0700); }
        if (is_dir($d) && is_writable($d)) { return $d; }
    }
    $d = sys_get_temp_dir() . '/pinses';
    if (!is_dir($d)) { @mkdir($d, 0700, true); @chmod($d, 0700); }
    return $d;
}

function pin_state_file() {
    $t = pin_request_token();
    if ($t === '') { return null; }
    return pin_state_dir() . '/' . hash('sha256', $t) . '.php';
}

function pin_state_load() {
    $f = pin_state_file();
    if ($f === null || !is_file($f)) { return null; }
    $raw = (string)@file_get_contents($f);
    $pos = strpos($raw, "\n");
    $json = ($pos === false) ? $raw : substr($raw, $pos + 1);
    $j = json_decode($json, true);
    return is_array($j) ? $j : null;
}

function pin_state_save($arr) {
    $f = pin_state_file();
    if ($f === null) { return; }
    $payload = "<?php http_response_code(403); exit; ?>\n" . json_encode($arr);
    @file_put_contents($f, $payload, LOCK_EX);
    @chmod($f, 0600);
    // Opportunistic GC: drop sessions untouched for 30 days.
    if (random_int(1, 100) === 1) {
        foreach ((array)@glob(pin_state_dir() . '/*') as $old) {
            if (is_file($old) && basename($old)[0] !== '.' && filemtime($old) < time() - 30 * 86400) { @unlink($old); }
        }
    }
}

function pin_state_clear() {
    $f = pin_state_file();
    if ($f !== null) { @unlink($f); }
}

function pin_logged_user() {
    $s = pin_state_load();
    return ($s && !empty($s['user'])) ? (string)$s['user'] : '';
}

function pin_state_cookies() {
    $s = pin_state_load();
    return ($s && !empty($s['cookies']) && is_array($s['cookies'])) ? $s['cookies'] : array();
}

function pin_cookie_header($cookies) {
    $parts = array();
    foreach ($cookies as $k => $v) { $parts[] = $k . '=' . $v; }
    return implode('; ', $parts);
}

/**
 * Performs one HTTP request and keeps every Set-Cookie header in $cookies.
 * Unlike pin_curl(), this also returns the HTTP status and the raw body, so
 * login can tell a bad password (200 + JSON error) from a Pinterest block
 * (429 + api_error_code 3051).
 */
function pin_http_request($url, $method = 'GET', $cookies = array(), $headers = array(), $body = null) {
    $jar = is_array($cookies) ? $cookies : array();
    $send = array_merge(array(
        'User-Agent: ' . PIN_UA,
        'Accept-Language: pt-BR,pt;q=0.9,en;q=0.8',
    ), $headers);
    if (!empty($jar)) { $send[] = 'Cookie: ' . pin_cookie_header($jar); }

    $opts = array(
        CURLOPT_URL => $url,
        CURLOPT_RETURNTRANSFER => true,
        CURLOPT_FOLLOWLOCATION => true,
        CURLOPT_MAXREDIRS => 5,
        CURLOPT_TIMEOUT => 30,
        CURLOPT_CONNECTTIMEOUT => 10,
        CURLOPT_ENCODING => '',
        CURLOPT_HTTPHEADER => $send,
        CURLOPT_HEADERFUNCTION => function ($ch, $line) use (&$jar) {
            if (preg_match('/^Set-Cookie:\s*([^=]+)=([^;]*)/i', $line, $m)) {
                $jar[trim($m[1])] = trim($m[2], " \t\"");
            }
            return strlen($line);
        },
    );
    if ($method === 'POST') {
        $opts[CURLOPT_POST] = true;
        $opts[CURLOPT_POSTFIELDS] = ($body === null ? '' : $body);
    }

    $ch = curl_init();
    curl_setopt_array($ch, $opts);
    $raw = curl_exec($ch);
    $code = (int)curl_getinfo($ch, CURLINFO_HTTP_CODE);
    $err = (string)curl_error($ch);
    curl_close($ch);

    return array('body' => $raw, 'code' => $code, 'cookies' => $jar, 'error' => $err);
}

/**
 * Calls /resource/<Resource>/create/ with the same form fields the Pinterest
 * web app uses: source_url, data=(options,context) and module_path. This works
 * both for UserSessionResource and for ApiResource (which wraps /v3/... URLs).
 */
function pin_resource_post($resource, $options, $cookies, $source_url = '/login/', $module_path = null) {
    $data = json_encode(array('options' => $options, 'context' => array()), JSON_UNESCAPED_SLASHES);
    $form = array('source_url' => $source_url, 'data' => $data);
    if ($module_path !== null) { $form['module_path'] = $module_path; }

    $headers = array(
        'Content-Type: application/x-www-form-urlencoded',
        'Accept: application/json, text/javascript, */*; q=0.01',
        'X-CSRFToken: ' . ($cookies['csrftoken'] ?? ''),
        'X-Requested-With: XMLHttpRequest',
        'X-Pinterest-AppState: active',
        'X-Pinterest-PWS-Handler: ' . PIN_LOGIN_HANDLER,
        'X-Pinterest-Source-Url: ' . $source_url,
        'X-APP-VERSION: ' . PIN_APP_VERSION,
        'Origin: https://www.pinterest.com',
        'Referer: https://www.pinterest.com' . ($source_url === '/login/' ? '/login/' : $source_url),
    );
    return pin_http_request(
        'https://www.pinterest.com/resource/' . $resource . '/create/',
        'POST', $cookies, $headers, http_build_query($form)
    );
}

/**
 * Calls /resource/<Resource>/<action>/ for logged-in mutations (save pin,
 * create/edit/delete board). Pinterest expects the same form encoding used by
 * its web app: source_url + data=(options,context) + a cache-busting "_".
 */
function pin_resource_action($resource, $action, $options, $cookies, $source_url = '/', $handler = 'www/[username].js') {
    $data = json_encode(array('options' => $options, 'context' => array()), JSON_UNESCAPED_SLASHES);
    $form = array(
        'source_url' => $source_url,
        'data' => $data,
        '_' => (string)round(microtime(true) * 1000),
    );
    $headers = array(
        'Content-Type: application/x-www-form-urlencoded',
        'Accept: application/json, text/javascript, */*; q=0.01',
        'X-CSRFToken: ' . ($cookies['csrftoken'] ?? ''),
        'X-Requested-With: XMLHttpRequest',
        'X-Pinterest-AppState: active',
        'X-Pinterest-PWS-Handler: ' . $handler,
        'X-Pinterest-Source-Url: ' . $source_url,
        'X-APP-VERSION: ' . PIN_APP_VERSION,
        'Origin: https://www.pinterest.com',
        'Referer: https://www.pinterest.com' . ($source_url === '/' ? '/' : $source_url),
    );
    return pin_http_request(
        'https://www.pinterest.com/resource/' . $resource . '/' . $action . '/',
        'POST', $cookies, $headers, http_build_query($form)
    );
}

/** Reads a parameter from GET, POST or a raw (urlencoded or JSON) body. */
function pin_param($name, $default = '') {
    if (isset($_GET[$name])) { return $_GET[$name]; }
    if (isset($_POST[$name])) { return $_POST[$name]; }
    if (!isset($GLOBALS['pin_raw_body'])) {
        $raw = array();
        $body = (string)@file_get_contents('php://input');
        if ($body !== '') {
            $json = json_decode($body, true);
            if (is_array($json)) { $raw = $json; }
            else { parse_str($body, $raw); }
        }
        $GLOBALS['pin_raw_body'] = $raw;
    }
    return array_key_exists($name, $GLOBALS['pin_raw_body'])
        ? $GLOBALS['pin_raw_body'][$name] : $default;
}

/** True when a parameter was actually sent (distinguishes absent from empty). */
function pin_has_param($name) {
    if (isset($_GET[$name]) || isset($_POST[$name])) { return true; }
    pin_param('__probe__');
    return array_key_exists($name, $GLOBALS['pin_raw_body']);
}

/** Aborts with a friendly error unless a Pinterest session is active. */
function pin_require_login() {
    if (pin_logged_user() === '') { pin_fail('entre na sua conta do Pinterest primeiro'); }
}

/** Persists refreshed cookies after a mutating request so the session survives. */
function pin_state_merge_cookies($cookies) {
    if (!is_array($cookies) || empty($cookies)) { return; }
    $state = pin_state_load();
    if (!is_array($state)) { $state = array(); }
    $old = (isset($state['cookies']) && is_array($state['cookies'])) ? $state['cookies'] : array();
    $state['cookies'] = array_merge($old, $cookies);
    $state['at'] = time();
    pin_state_save($state);
}

/**
 * Translates Pinterest's internal error codes into short Portuguese messages.
 * Code 3051 + HTTP 429 is Pinterest's anti-bot/rate-limit response; it is not
 * a wrong password, so telling the user to check their credentials would only
 * cause more failed attempts.
 */
function pin_login_error($rr, $http_code = 0) {
    $e = (is_array($rr) && isset($rr['error']) && is_array($rr['error'])) ? $rr['error'] : array();
    $api = (int)($e['api_error_code'] ?? 0);
    $http = (int)($e['http_status'] ?? $http_code);
    $msg = trim((string)($e['message_detail'] ?? ($e['message'] ?? '')));

    if ($http === 429 || $api === 3051) {
        return 'Pinterest bloqueou temporariamente o login deste servidor. Aguarde alguns minutos e tente de novo.';
    }
    switch ($api) {
        case 6061: return 'Nao foi possivel gerar o QR code. Tente novamente.';
        case 6062: return 'O QR code expirou. Gere um novo.';
        case 6068: return 'QR code ainda nao confirmado no aplicativo do Pinterest.';
        case 30:   return 'Conta do Pinterest nao encontrada.';
        case 82:   return 'Esta conta do Pinterest esta desativada.';
        case 4951: return 'Esta conta usa login SSO; entre pelo site do Pinterest.';
    }
    if ($msg === '' || strcasecmp($msg, 'None') === 0) { $msg = 'credenciais invalidas'; }
    return $msg;
}

function pin_qr_url($token) {
    return 'https://www.pinterest.com/qr_code_login/' . rawurlencode((string)$token);
}

// ---------------------------------------------------------------------------
// Transport

function pin_curl($url, $extra_headers = array()) {
    $headers = array_merge(array(
        'User-Agent: ' . PIN_UA,
        'Accept: */*',
    ), $extra_headers);
    $cookies = pin_state_cookies();
    if (!empty($cookies)) {
        $headers[] = 'Cookie: ' . pin_cookie_header($cookies);
    }
    for ($try = 0; $try < 2; $try++) {
        $ch = curl_init();
        $opts = array(
            CURLOPT_URL => $url,
            CURLOPT_RETURNTRANSFER => true,
            CURLOPT_FOLLOWLOCATION => true,
            CURLOPT_MAXREDIRS => 5,
            CURLOPT_TIMEOUT => 25,
            CURLOPT_CONNECTTIMEOUT => 10,
            CURLOPT_ENCODING => '',
            CURLOPT_HTTPHEADER => $headers,
        );
        curl_setopt_array($ch, $opts);
        $body = curl_exec($ch);
        $code = curl_getinfo($ch, CURLINFO_HTTP_CODE);
        curl_close($ch);
        if ($body !== false && $code >= 200 && $code < 300) {
            return $body;
        }
    }
    return false;
}

/**
 * Calls one of Pinterest's internal JSON resources. No cookies are required
 * for anonymous calls; if a session token is set (via login) the handler
 * header includes it so Pinterest treats the request as logged‑in.
 */
function pin_api_try($resource, $handler, $options, $source_url = '/') {
    $data = json_encode(array('options' => $options, 'context' => array()));
    $url = 'https://www.pinterest.com/resource/' . $resource . '/get/?source_url=' . rawurlencode($source_url) . '&data=' . rawurlencode($data);
    $extra = array(
        'X-Pinterest-PWS-Handler: ' . $handler,
        'X-Requested-With: XMLHttpRequest',
        'X-Pinterest-AppState: active',
        'X-Pinterest-Source-Url: ' . $source_url,
        'Referer: https://www.pinterest.com' . ($source_url === '/' ? '/' : $source_url),
    );
    $body = pin_curl($url, $extra);
    if ($body === false) { return null; }
    $json = json_decode($body, true);
    if (!is_array($json) || !isset($json['resource_response'])) { return null; }
    $rr = $json['resource_response'];
    if (($rr['status'] ?? '') !== 'success') { return null; }
    return $rr;
}

function pin_api($resource, $handler, $options) {
    $rr = pin_api_try($resource, $handler, $options);
    if ($rr === null) { pin_fail('pinterest request failed'); }
    return $rr;
}

/** Recursively collects pin-looking objects from a related/module response. */
function pin_collect_related($node, &$out, &$seen, $limit, $skipId) {
    if (!is_array($node) || count($out) >= $limit) { return; }
    $id = isset($node['id']) ? pin_numeric_id($node) : '';
    if ($id !== '' && isset($node['images']) && !isset($seen[$id]) && $id !== $skipId) {
        $seen[$id] = true;
        $out[] = pin_compact_pin($node);
        if (count($out) >= $limit) { return; }
    }
    foreach ($node as $value) {
        if (is_array($value)) {
            pin_collect_related($value, $out, $seen, $limit, $skipId);
            if (count($out) >= $limit) { return; }
        }
    }
}

// ---------------------------------------------------------------------------
// Field extractors (same as before, unchanged)

function pin_numeric_id($item) {
    if (isset($item['id']) && ctype_digit((string)$item['id'])) { return (string)$item['id']; }
    if (isset($item['node_id'])) {
        $decoded = base64_decode($item['node_id'], true);
        if (is_string($decoded) && strpos($decoded, 'Pin:') === 0) {
            return substr($decoded, 4);
        }
    }
    return (string)($item['id'] ?? '');
}

function pin_image_url($item, $size = '236x') {
    $images = $item['images'] ?? array();
    if (isset($images[$size]['url'])) { return $images[$size]['url']; }
    foreach ($images as $img) {
        if (is_array($img) && isset($img['url'])) { return $img['url']; }
    }
    return '';
}

function pin_trim($s, $max) {
    $s = trim(preg_replace('/\s+/u', ' ', (string)$s));
    if (function_exists('mb_strlen')) {
        return mb_strlen($s) > $max ? mb_substr($s, 0, $max) . '...' : $s;
    }
    return strlen($s) > $max ? substr($s, 0, $max) . '...' : $s;
}

function pin_compact_pin($p) {
    $pinner = $p['pinner'] ?? ($p['closeup_attribution'] ?? array());
    $board = $p['board'] ?? array();
    $slug = '';
    if (isset($board['url']) && preg_match('#^/([^/]+)/([^/]+)/?$#', $board['url'], $m)) {
        $slug = $m[2];
    } elseif (isset($board['slug'])) {
        $slug = (string)$board['slug'];
    }
    $apd = $p['aggregated_pin_data'] ?? array();
    $apdId = is_array($apd) ? (string)($apd['id'] ?? '') : (string)$apd;
    $liked = -1; // unknown
    if (isset($p['has_been_liked'])) { $liked = !empty($p['has_been_liked']) ? 1 : 0; }
    elseif (isset($p['is_liked'])) { $liked = !empty($p['is_liked']) ? 1 : 0; }
    elseif (isset($p['liked_by_me'])) { $liked = !empty($p['liked_by_me']) ? 1 : 0; }
    elseif (isset($p['native_like']) && is_array($p['native_like']) && array_key_exists('liked', $p['native_like'])) {
        $liked = !empty($p['native_like']['liked']) ? 1 : 0;
    }
    $myReaction = '';
    return array(
        'id' => pin_numeric_id($p),
        'ti' => pin_trim($p['grid_title'] ?? ($p['title'] ?? ''), 80),
        'de' => pin_trim($p['description'] ?? ($p['closeup_description'] ?? ''), 400),
        'im' => pin_image_url($p, '236x'),
        'im4' => pin_image_url($p, '474x'),
        'un' => (string)($pinner['full_name'] ?? ''),
        'us' => (string)($pinner['username'] ?? ''),
        'bd' => (string)($board['name'] ?? ''),
        'bus' => (string)($board['owner']['username'] ?? ''),
        'bs' => $slug,
        'ct' => (string)($p['created_at'] ?? ''),
        'cc' => (int)($p['comment_count'] ?? ($p['aggregated_pin_data']['comment_count'] ?? 0)),
        'rc' => (int)($p['total_reaction_count'] ?? 0),
        'apd' => $apdId,
        'lk' => $liked,
        'mr' => $myReaction,
    );
}

function pin_compact_board($b) {
    $cover = '';
    foreach (array('cover_images', 'images') as $key) {
        if (isset($b[$key]['236x']['url'])) { $cover = $b[$key]['236x']['url']; break; }
        if (isset($b[$key]['236x'][0]['url'])) { $cover = $b[$key]['236x'][0]['url']; break; }
    }
    if ($cover === '' && !empty($b['image_cover_url'])) { $cover = (string)$b['image_cover_url']; }
    $slug = '';
    if (isset($b['url']) && preg_match('#^/([^/]+)/([^/]+)/?$#', $b['url'], $m)) {
        $slug = $m[2];
    } elseif (isset($b['slug'])) {
        $slug = (string)$b['slug'];
    }
    return array(
        'id' => (string)($b['id'] ?? ''),
        'n' => pin_trim($b['name'] ?? '', 80),
        'd' => pin_trim($b['description'] ?? '', 200),
        'c' => $cover,
        'us' => (string)($b['owner']['username'] ?? ''),
        'sl' => $slug,
        'pc' => (int)($b['pin_count'] ?? 0),
        'fc' => (int)($b['follower_count'] ?? 0),
    );
}

function pin_emit($kind, $items, $next, $extra = array()) {
    $out = array_merge(array(
        'ok' => 1,
        'k' => $kind,
        'it' => array_values($items),
        'nx' => (string)($next ?? ''),
    ), $extra);
    echo json_encode($out);
    exit;
}

// ---------------------------------------------------------------------------
// Operations

pin_rate_limit();

$op = isset($_GET['op']) ? (string)$_GET['op'] : '';
$n = isset($_GET['n']) ? (int)$_GET['n'] : 10;
if ($n < 1) { $n = 10; }
if ($n > 50) { $n = 50; }
$bm = isset($_GET['bm']) ? (string)$_GET['bm'] : '';
$cache_key = $_SERVER['QUERY_STRING'] ?? $op;

$no_cache = in_array($op, array('login', 'logout', 'me', 'home', 'qrstart', 'qrpoll', 'qr', 'related',
    'myboards', 'boardsave', 'boardcreate', 'boardedit', 'boarddelete',
    'comments', 'comment', 'commentdelete', 'commentlike', 'commentunlike', 'pinlike', 'pinunlike'), true) || pin_logged_user() !== '';
$cached = $no_cache ? null : pin_cache_get($cache_key);
if ($cached !== null) { echo $cached; exit; }

ob_start();

switch ($op) {

case 'search': {
    $q = trim((string)($_GET['q'] ?? ''));
    $scope = ($_GET['scope'] ?? 'pins') === 'boards' ? 'boards' : 'pins';
    if ($q === '') { pin_fail('missing q'); }
    $items = array();
    $seen = array();
    $next = $bm;
    $tries = 0;
    while (count($items) < $n && $tries < 6) {
        $tries++;
        $options = array('query' => $q, 'scope' => $scope, 'page_size' => $n);
        if ($next !== '') { $options['bookmarks'] = array($next); }
        $rr = pin_api('BaseSearchResource', 'www/search-index/search-page.v2.ts', $options);
        $results = $rr['data']['results'] ?? array();
        foreach ($results as $r) {
            if (($r['type'] ?? '') === 'promotion' || !empty($r['is_promoted'])) { continue; }
            $rid = $scope === 'boards' ? (string)($r['id'] ?? '') : pin_numeric_id($r);
            if ($rid !== '' && isset($seen[$rid])) { continue; }
            if ($rid !== '') { $seen[$rid] = true; }
            $items[] = $scope === 'boards' ? pin_compact_board($r) : pin_compact_pin($r);
            if (count($items) >= $n) { break; }
        }
        $next = (string)($rr['bookmark'] ?? '');
        if ($next === '' || $next === '-end-' || count($results) === 0) { break; }
    }
    pin_emit($scope === 'boards' ? 'boards' : 'pins', $items, $next);
    break;
}

case 'user': {
    $u = preg_replace('/[^A-Za-z0-9_]/', '', (string)($_GET['u'] ?? ''));
    if ($u === '') { pin_fail('missing u'); }
    $rr = pin_api('UserResource', 'www/[username].js', array('username' => $u));
    $d = $rr['data'] ?? array();
    if (!is_array($d) || empty($d['username'])) { pin_fail('user not found'); }
    pin_emit('user', array(), '', array('u' => array(
        'us' => (string)$d['username'],
        'un' => (string)($d['full_name'] ?? ''),
        'ab' => pin_trim($d['about'] ?? '', 300),
        'im' => (string)($d['image_medium_url'] ?? ''),
        'fc' => (int)($d['follower_count'] ?? 0),
        'pc' => (int)($d['pin_count'] ?? 0),
        'bc' => (int)($d['board_count'] ?? 0),
    )));
    break;
}

case 'userpins':
case 'userboards': {
    $u = preg_replace('/[^A-Za-z0-9_]/', '', (string)($_GET['u'] ?? ''));
    if ($u === '') { pin_fail('missing u'); }
    if ($op === 'userpins') {
        $options = array(
            'username' => $u, 'page_size' => $n, 'field_set_key' => 'mobile_grid_item',
            'add_vase' => false, 'gated' => true, 'is_own_profile_pins' => false,
        );
        if ($bm !== '') { $options['bookmarks'] = array($bm); }
        $rr = pin_api('UserPinsResource', 'www/[username].js', $options);
        $items = array();
        foreach (($rr['data'] ?? array()) as $p) { $items[] = pin_compact_pin($p); }
        pin_emit('pins', $items, $rr['bookmark'] ?? '');
    } else {
        $options = array(
            'username' => $u, 'field_set_key' => 'profile_grid_item',
            'filter_stories' => false, 'sort' => 'last_pinned_to', 'page_size' => $n,
        );
        if ($bm !== '') { $options['bookmarks'] = array($bm); }
        $rr = pin_api('BoardsFeedResource', 'www/[username].js', $options);
        $items = array();
        foreach (($rr['data'] ?? array()) as $b) {
            $type = (string)($b['type'] ?? '');
            if ($type === '' || $type === 'board') { $items[] = pin_compact_board($b); }
        }
        pin_emit('boards', $items, $rr['bookmark'] ?? '');
    }
    break;
}

case 'board':
case 'boardpins': {
    $u = preg_replace('/[^A-Za-z0-9_]/', '', (string)($_GET['u'] ?? ''));
    $s = preg_replace('/[^A-Za-z0-9-]/', '', (string)($_GET['s'] ?? ''));
    if ($u === '' || $s === '') { pin_fail('missing u/s'); }
    if ($op === 'board') {
        $rr = pin_api('BoardResource', 'www/[username]/[slug].js', array('username' => $u, 'slug' => $s));
        $d = $rr['data'] ?? array();
        if (!is_array($d) || empty($d['id'])) { pin_fail('board not found'); }
        $d['url'] = '/' . $u . '/' . $s . '/';
        pin_emit('board', array(), '', array('b' => pin_compact_board($d)));
    } else {
        // BoardFeedResource insists on a numeric board_id; resolve it from
        // username/slug once (the caller may also pass it as &bid=).
        $bid = preg_replace('/[^0-9]/', '', (string)($_GET['bid'] ?? ''));
        if ($bid === '') {
            $info = pin_api('BoardResource', 'www/[username]/[slug].js', array('username' => $u, 'slug' => $s));
            $bid = (string)($info['data']['id'] ?? '');
            if ($bid === '') { pin_fail('board not found'); }
        }
        $options = array(
            'board_id' => $bid, 'page_size' => $n, 'field_set_key' => 'grid_item',
            'add_vase' => false, 'gated' => true,
        );
        if ($bm !== '') { $options['bookmarks'] = array($bm); }
        $rr = pin_api('BoardFeedResource', 'www/[username]/[slug].js', $options);
        $items = array();
        foreach (($rr['data'] ?? array()) as $p) {
            if (($p['type'] ?? '') === 'pin') { $items[] = pin_compact_pin($p); }
        }
        pin_emit('pins', $items, $rr['bookmark'] ?? '');
    }
    break;
}

case 'pin': {
    $id = preg_replace('/[^0-9]/', '', (string)($_GET['id'] ?? ''));
    if ($id === '') { pin_fail('missing id'); }
    // PinResource wants the numeric id under the (oddly named) "id" option.
    // No field_set_key: the closeup field sets come back trimmed; omitting it
    // returns the full pin (images, pinner, board, description).
    $rr = pin_api('PinResource', 'www/pin/[id].js', array('id' => $id));
    $d = $rr['data'] ?? array();
    if (!is_array($d) || empty($d['id'])) { pin_fail('pin not found'); }
    pin_emit('pin', array(pin_compact_pin($d)), '');
    break;
}

case 'comments': {
    $pid = preg_replace('/[^0-9]/', '', (string)($_GET['id'] ?? ''));
    if ($pid === '') { pin_fail('missing id'); }
    $apd = preg_replace('/[^0-9]/', '', (string)($_GET['apd'] ?? ''));
    if ($apd === '') {
        $pr = pin_api_try('PinResource', 'www/pin/[id].js', array('id' => $pid, 'field_set_key' => 'detailed'));
        if ($pr !== null && is_array($pr['data'] ?? null)) {
            $d = $pr['data'];
            $apd = is_array($d['aggregated_pin_data'] ?? null) ? (string)($d['aggregated_pin_data']['id'] ?? '') : (string)($d['aggregated_pin_data'] ?? '');
        }
    }
    $rr = null;
    // Try modern unified comments shapes.
    $apdNum = ($apd !== '' && ctype_digit($apd)) ? (int)$apd : $apd;
    $pidNum = ($pid !== '' && ctype_digit($pid)) ? (int)$pid : $pid;
    $bases = array();
    if ($apd !== '') {
        $bases[] = array('aggregated_pin_data_id' => $apdNum, 'page_size' => $n);
        $bases[] = array('aggregated_pin_data_id' => $apd, 'page_size' => $n);
        $bases[] = array('aggregated_pin_data' => $apdNum, 'page_size' => $n);
        $bases[] = array('object_id' => $apd, 'page_size' => $n);
        $bases[] = array('objectId' => $apd, 'page_size' => $n);
    }
    $bases[] = array('pin_id' => $pid, 'page_size' => $n);
    $bases[] = array('pin_id' => $pidNum, 'page_size' => $n);
    $bases[] = array('source_interest_id' => $pid, 'source_interest_type' => 'pin', 'page_size' => $n);
    $bases[] = array('id' => $pid, 'page_size' => $n);
    $source = '/pin/' . $pid . '/';
    $resources = array(
        array('UnifiedCommentsResource', 'www/pin/[id].js'),
        array('AggregatedCommentResource', 'www/pin/[id].js'),
        array('PinCommentListResource', 'www/pin/[id].js'),
        array('CommentRepliesResource', 'www/pin/[id].js'),
        array('PinCommentsResource', 'www/pin/[id].js'),
        array('RelatedPinFeedResource', 'www/pin/[id].js'),
    );
    foreach ($resources as $res) {
        foreach ($bases as $options) {
            $opts = $options;
            if ($bm !== '') { $opts['bookmarks'] = array($bm); }
            $rr = pin_api_try($res[0], $res[1], $opts, $source);
            if ($rr !== null) { break 2; }
        }
    }
    if ($rr === null) {
        pin_emit('comments', array(), '', array('apd' => $apd, 'warn' => 'unavailable'));
        break;
    }
    $items = array();
    $data = $rr['data'] ?? array();
    $list = array();
    if (is_array($data) && isset($data[0])) $list = $data;
    elseif (is_array($data) && isset($data['comments']) && is_array($data['comments'])) $list = $data['comments'];
    elseif (is_array($data) && isset($data['results']) && is_array($data['results'])) $list = $data['results'];
    foreach ($list as $c) {
        if (!is_array($c)) continue;
        $user = $c['user'] ?? ($c['commenter'] ?? ($c['creator'] ?? array()));
        if (isset($c['data']) && is_array($c['data'])) $c = array_merge($c, $c['data']);
        $text = $c['text'] ?? ($c['comment'] ?? ($c['comment_text'] ?? ''));
        if (is_array($text)) $text = (string)($text['text'] ?? ($text['body'] ?? ''));
        $items[] = array(
            'id' => (string)($c['id'] ?? ($c['comment_id'] ?? '')),
            'tx' => pin_trim($text, 500),
            'us' => (string)(is_array($user) ? ($user['username'] ?? '') : ''),
            'un' => (string)(is_array($user) ? ($user['full_name'] ?? ($user['username'] ?? '')) : ''),
            'im' => (string)(is_array($user) ? ($user['image_medium_url'] ?? ($user['image_small_url'] ?? '')) : ''),
            'ct' => (string)($c['created_at'] ?? ''),
            'lc' => (int)($c['like_count'] ?? ($c['helpful_count'] ?? ($c['reaction_counts']['1'] ?? 0))),
            'lk' => !empty($c['done_by_me']) ? 1 : 0,
            'tg' => (string)($c['tag'] ?? ($c['type'] ?? '')),
        );
    }
    pin_emit('comments', $items, $rr['bookmark'] ?? '', array('apd' => $apd));
    break;
}

case 'comment': {
    pin_require_login();
    $pid = preg_replace('/[^0-9]/', '', (string)pin_param('id'));
    $text = trim((string)pin_param('text'));
    if ($pid === '' || $text === '') { pin_fail('missing id/text'); }
    $apd = preg_replace('/[^0-9]/', '', (string)pin_param('apd'));
    if ($apd === '') {
        $pr = pin_api_try('PinResource', 'www/pin/[id].js', array('id' => $pid, 'field_set_key' => 'detailed'));
        if ($pr !== null && is_array($pr['data'] ?? null)) {
            $d = $pr['data'];
            $apd = is_array($d['aggregated_pin_data'] ?? null) ? (string)($d['aggregated_pin_data']['id'] ?? '') : (string)($d['aggregated_pin_data'] ?? '');
        }
    }
    if ($apd === '') { pin_fail('comentarios indisponiveis para este pin'); }
    $cookies = pin_state_cookies();
    $source = '/pin/' . $pid . '/';
    $attempts = array(
        array('AggregatedCommentResource', 'create', array('aggregated_pin_data_id' => $apd, 'pin_id' => $pid, 'text' => $text)),
        array('AggregatedCommentResource', 'create', array('objectId' => $apd, 'pinId' => $pid, 'text' => $text)),
        array('UnifiedCommentsResource', 'create', array('aggregated_pin_data_id' => $apd, 'pin_id' => $pid, 'text' => $text)),
    );
    $lastRr = array(); $lastCode = 0; $lastMsg = '';
    foreach ($attempts as $a) {
        $res = pin_resource_action($a[0], $a[1], $a[2], $cookies, $source, 'www/pin/[id].js');
        pin_state_merge_cookies($res['cookies']);
        $cookies = pin_state_cookies();
        $json = json_decode((string)$res['body'], true);
        $rr = (is_array($json) && isset($json['resource_response'])) ? $json['resource_response'] : array();
        if (($rr['status'] ?? '') === 'success') { pin_emit('comment', array(), ''); break 2; }
        $lastRr = $rr; $lastCode = $res['code'];
        $m = (string)($rr['error']['message'] ?? ($rr['message'] ?? ''));
        if ($m !== '' && strcasecmp($m, 'None') !== 0) $lastMsg = $m;
    }
    $detail = pin_login_error($lastRr, $lastCode);
    if (($detail === 'credenciais invalidas' || $detail === 'falha na solicitacao') && $lastMsg !== '') $detail = $lastMsg;
    pin_fail('nao foi possivel comentar: ' . $detail);
    break;
}

case 'commentlike':
case 'commentunlike': {
    pin_require_login();
    $cid = preg_replace('/[^0-9]/', '', (string)pin_param('comment_id'));
    $pid = preg_replace('/[^0-9]/', '', (string)pin_param('id'));
    if ($cid === '') { pin_fail('missing comment_id'); }
    $action = ($op === 'commentlike') ? 'create' : 'delete';
    $cookies = pin_state_cookies();
    $res = pin_resource_action('PinCommentLikeResource', $action,
        array('comment_id' => $cid),
        $cookies, $pid ? '/pin/' . $pid . '/' : '/', 'www/pin/[id].js');
    pin_state_merge_cookies($res['cookies']);
    $json = json_decode((string)$res['body'], true);
    $rr = (is_array($json) && isset($json['resource_response'])) ? $json['resource_response'] : array();
    if (($rr['status'] ?? '') !== 'success') {
        pin_fail('nao foi possivel curtir comentario: ' . pin_login_error($rr, $res['code']));
    }
    pin_emit($op, array(), '');
    break;
}

case 'pinlike':
case 'pinunlike': {
    pin_require_login();
    $pid = preg_replace('/[^0-9]/', '', (string)pin_param('id'));
    if ($pid === '') { pin_fail('missing id'); }
    $action = ($op === 'pinlike') ? 'create' : 'delete';
    $cookies = pin_state_cookies();
    $source = '/pin/' . $pid . '/';
    $attempts = array(
        array('PinLikeResource', $action, array('pin_id' => $pid)),
        array('PinLikeResource', $action, array('id' => $pid)),
        array('PinReactionResource', $action, array('pin_id' => $pid, 'reaction_type' => 1)),
        array('PinReactionResource', $action, array('pin_id' => $pid, 'reaction_type' => '1')),
    );
    $lastRr = array(); $lastCode = 0; $lastMsg = '';
    foreach ($attempts as $a) {
        $res = pin_resource_action($a[0], $a[1], $a[2], $cookies, $source, 'www/pin/[id].js');
        pin_state_merge_cookies($res['cookies']);
        $cookies = pin_state_cookies();
        $json = json_decode((string)$res['body'], true);
        $rr = (is_array($json) && isset($json['resource_response'])) ? $json['resource_response'] : array();
        if (($rr['status'] ?? '') === 'success') {
            pin_emit($op, array(), '', array('liked' => ($op === 'pinlike') ? 1 : 0));
            break 2;
        }
        $lastRr = $rr; $lastCode = $res['code'];
        $m = (string)($rr['error']['message'] ?? ($rr['message'] ?? ''));
        if ($m !== '' && strcasecmp($m, 'None') !== 0) $lastMsg = $m;
        $code = (int)($rr['error']['api_error_code'] ?? 0);
        // Auth/session rejected for this mutation endpoint: do not keep trying shapes.
        if ($code === 7 || $code === 401 || $res['code'] == 401 || $res['code'] == 403) {
            pin_fail('sessao do Pinterest nao permite curtir por este app. Saia e entre de novo; se continuar, o Pinterest bloqueou esta acao neste proxy.');
        }
    }
    $detail = pin_login_error($lastRr, $lastCode);
    if (($detail === 'credenciais invalidas' || $detail === 'falha na solicitacao') && $lastMsg !== '') $detail = $lastMsg;
    // Keep session valid for feed/account actions; Pinterest blocks this specific mutation.
    if ($detail === 'credenciais invalidas') {
        $detail = 'Pinterest recusou esta acao para esta sessao (pode exigir login web/cookies novos). Saia e entre de novo.';
    }
    pin_fail('nao foi possivel curtir pin: ' . $detail);
    break;
}

case 'related': {
    $id = trim((string)($_GET['id'] ?? ''));
    $q = trim((string)($_GET['q'] ?? ''));
    $items = array();
    $seen = array();
    $logged = pin_logged_user() !== '';
    if ($logged && $id !== '' && ctype_digit($id)) {
        // Pinterest has changed the option name over time; try both shapes.
        foreach (array('pin_id', 'id') as $idKey) {
            $options = array($idKey => $id, 'page_size' => $n);
            if ($bm !== '') { $options['bookmarks'] = array($bm); }
            $rr = pin_api_try('RelatedModulesResource', 'www/pin/[id].js', $options);
            if ($rr !== null) {
                pin_collect_related($rr['data'] ?? array(), $items, $seen, $n, $id);
                if (count($items) > 0) { break; }
            }
        }
    }
    if (count($items) === 0) {
        // Anonymous fallback: Pinterest rejects RelatedModulesResource without a
        // session, so search for the pin's own title/description instead.
        if ($q === '' && $id !== '') {
            $pin = pin_api_try('PinResource', 'www/pin/[id].js', array('id' => $id));
            if ($pin !== null && is_array($pin['data'] ?? null)) {
                $d = $pin['data'];
                $q = trim((string)($d['grid_title'] ?? ($d['title'] ?? '')));
                $desc = trim((string)($d['description'] ?? ''));
                if ($desc !== '') { $q = $q === '' ? $desc : $q . ' ' . $desc; }
            }
        }
        if ($q === '') { pin_fail('related needs q'); }
        $options = array('query' => $q, 'scope' => 'pins', 'page_size' => $n);
        if ($bm !== '') { $options['bookmarks'] = array($bm); }
        $rr = pin_api('BaseSearchResource', 'www/search-index/search-page.v2.ts', $options);
        $results = $rr['data']['results'] ?? array();
        foreach ($results as $r) {
            if (($r['type'] ?? '') === 'promotion' || !empty($r['is_promoted'])) { continue; }
            $rid = pin_numeric_id($r);
            if ($rid === '' || $rid === $id || isset($seen[$rid])) { continue; }
            $seen[$rid] = true;
            $items[] = pin_compact_pin($r);
            if (count($items) >= $n) { break; }
        }
    }
    pin_emit('pins', $items, '');
    break;
}

case 'myboards': {
    // Real boards owned by the logged-in account. Same payload as userboards,
    // but resolved from the session instead of an explicit username, so the
    // save picker can offer the account's own boards.
    pin_require_login();
    $u = pin_logged_user();
    $options = array(
        'username' => $u, 'field_set_key' => 'profile_grid_item',
        'filter_stories' => false, 'sort' => 'last_pinned_to', 'page_size' => $n,
    );
    if ($bm !== '') { $options['bookmarks'] = array($bm); }
    $rr = pin_api('BoardsFeedResource', 'www/[username].js', $options);
    $items = array();
    foreach (($rr['data'] ?? array()) as $b) {
        $type = (string)($b['type'] ?? '');
        if ($type === '' || $type === 'board') { $items[] = pin_compact_board($b); }
    }
    pin_emit('boards', $items, $rr['bookmark'] ?? '', array('u' => array('us' => $u)));
    break;
}

case 'boardsave': {
    // Save (repin) an existing pin into one of the account's boards.
    pin_require_login();
    $bid = preg_replace('/[^0-9]/', '', (string)pin_param('board_id'));
    $pid = preg_replace('/[^0-9]/', '', (string)pin_param('pin_id'));
    if ($bid === '' || $pid === '') { pin_fail('missing board_id/pin_id'); }
    $cookies = pin_state_cookies();
    $res = pin_resource_action(
        'RepinResource', 'create',
        array('board_id' => $bid, 'pin_id' => $pid, 'section' => null, 'is_buyable_pin' => false),
        $cookies, '/pin/' . $pid . '/', 'www/pin/[id].js'
    );
    pin_state_merge_cookies($res['cookies']);
    $json = json_decode((string)$res['body'], true);
    $rr = (is_array($json) && isset($json['resource_response'])) ? $json['resource_response'] : array();
    if (($rr['status'] ?? '') !== 'success') {
        pin_fail('nao foi possivel salvar o pin: ' . pin_login_error($rr, $res['code']));
    }
    pin_emit('boardsave', array(), '', array('board' => $bid, 'pin' => $pid));
    break;
}

case 'boardcreate': {
    // Create a real Pinterest board for the logged-in account.
    pin_require_login();
    $name = trim((string)pin_param('name'));
    $desc = trim((string)pin_param('description'));
    $privacy = pin_param('privacy') === 'secret' ? 'secret' : 'public';
    if ($name === '') { pin_fail('missing name'); }
    $u = pin_logged_user();
    $cookies = pin_state_cookies();
    $res = pin_resource_action(
        'BoardResource', 'create',
        array(
            'name' => $name, 'description' => $desc, 'category' => 'other',
            'privacy' => $privacy, 'layout' => 'default',
            'collab_board_email' => 'true', 'collaborator_invites_enabled' => 'true',
        ),
        $cookies, '/' . rawurlencode($u) . '/boards/', 'www/[username].js'
    );
    pin_state_merge_cookies($res['cookies']);
    $json = json_decode((string)$res['body'], true);
    $rr = (is_array($json) && isset($json['resource_response'])) ? $json['resource_response'] : array();
    if (($rr['status'] ?? '') !== 'success') {
        pin_fail('nao foi possivel criar o board: ' . pin_login_error($rr, $res['code']));
    }
    $d = $rr['data'] ?? array();
    if (!is_array($d) || empty($d['id'])) { pin_fail('board criado, mas a resposta veio vazia'); }
    if (empty($d['url'])) {
        $slug = (string)($d['slug'] ?? '');
        $d['url'] = '/' . $u . '/' . ($slug === '' ? (string)$d['id'] : $slug) . '/';
    }
    if (empty($d['owner']['username'])) { $d['owner'] = array('username' => $u); }
    pin_emit('board', array(), '', array('b' => pin_compact_board($d)));
    break;
}

case 'boardedit': {
    // Rename / change the description or privacy of a real board.
    pin_require_login();
    $bid = preg_replace('/[^0-9]/', '', (string)pin_param('board_id'));
    $name = trim((string)pin_param('name'));
    if ($bid === '' || $name === '') { pin_fail('missing board_id/name'); }
    // Only touch the fields the client sent, so renaming a board never wipes
    // its description or turns a secret board public.
    $options = array('board_id' => $bid, 'name' => $name);
    if (pin_has_param('description')) {
        $options['description'] = trim((string)pin_param('description'));
    }
    if (pin_has_param('privacy')) {
        $options['privacy'] = pin_param('privacy') === 'secret' ? 'secret' : 'public';
    }
    $cookies = pin_state_cookies();
    $res = pin_resource_action(
        'BoardResource', 'update', $options,
        $cookies, '/', 'www/[username]/board/[slug].js'
    );
    pin_state_merge_cookies($res['cookies']);
    $json = json_decode((string)$res['body'], true);
    $rr = (is_array($json) && isset($json['resource_response'])) ? $json['resource_response'] : array();
    if (($rr['status'] ?? '') !== 'success') {
        pin_fail('nao foi possivel alterar o board: ' . pin_login_error($rr, $res['code']));
    }
    $d = $rr['data'] ?? array();
    pin_emit('board', array(), '', array('b' => is_array($d) ? pin_compact_board($d) : array()));
    break;
}

case 'boarddelete': {
    // Delete a real board (Pinterest requires the logged-in owner).
    pin_require_login();
    $bid = preg_replace('/[^0-9]/', '', (string)pin_param('board_id'));
    if ($bid === '') { pin_fail('missing board_id'); }
    $cookies = pin_state_cookies();
    $res = pin_resource_action(
        'BoardResource', 'delete', array('board_id' => $bid),
        $cookies, '/', 'www/[username].js'
    );
    pin_state_merge_cookies($res['cookies']);
    $json = json_decode((string)$res['body'], true);
    $rr = (is_array($json) && isset($json['resource_response'])) ? $json['resource_response'] : array();
    if (($rr['status'] ?? '') !== 'success') {
        pin_fail('nao foi possivel excluir o board: ' . pin_login_error($rr, $res['code']));
    }
    pin_emit('boarddelete', array(), '', array('board' => $bid));
    break;
}

case 'login': {
    // Current Pinterest web flow: GET /login/ for csrf + cookies, then POST
    // UserSessionResource/create/. Cookies are stored per client and reused by
    // every later pin_api() call, so the feed/profile come back authenticated.
    //
    // Pinterest's current front-end sends extra options (get_user,
    // app_type_from_client, ui_component, handler). Older payloads containing
    // only username_or_email/password are treated as bot traffic and often
    // answered with HTTP 429 / api_error_code 3051.
    $user = trim((string)($_POST['username'] ?? $_GET['username'] ?? ''));
    $pass = (string)($_POST['password'] ?? $_GET['password'] ?? '');
    if ($user === '' || $pass === '') { pin_fail('missing credentials'); }
    if (strlen($pass) > 200) { pin_fail('bad credentials'); }

    $t = pin_new_token();
    pin_set_token($t);

    $page = pin_http_request('https://www.pinterest.com/login/', 'GET', array(), array(
        'Accept: text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
    ));
    if ($page['body'] === false || $page['code'] >= 400) {
        pin_fail('login: nao foi possivel abrir o Pinterest. Tente de novo.');
    }
    $cookies = $page['cookies'];
    if (($cookies['csrftoken'] ?? '') === '') {
        pin_fail('login: Pinterest nao retornou o token de seguranca. Tente de novo.');
    }

    $options = array(
        'username_or_email' => $user,
        'password' => $pass,
        'get_user' => true,
        'app_type_from_client' => 5,
        'visited_pages_before_login' => '[]',
        'ui_component' => PIN_LOGIN_UI,
        'handler' => PIN_LOGIN_HANDLER,
    );
    $res = pin_resource_post(
        'UserSessionResource', $options, $cookies, '/login/',
        'App()>LoginPage()>Login()>Button(class_name=primary, text=Log in, type=submit, size=large)'
    );
    $json = json_decode((string)$res['body'], true);
    $rr = (is_array($json) && isset($json['resource_response'])) ? $json['resource_response'] : array();
    if (($rr['status'] ?? '') !== 'success') {
        if (!is_array($json) && $res['code'] >= 400) {
            $msg = pin_login_error(array(), $res['code']);
        } else {
            $msg = pin_login_error($rr, $res['code']);
        }
        pin_fail('login: ' . $msg);
    }

    $cookies = $res['cookies'];
    $name = $user;
    $d = $rr['data'] ?? array();
    $hasUser = is_array($d) && (!empty($d['user']['id']) || !empty($d['user']['username'])
        || !empty($d['username']) || !empty($d['id']));
    if (is_array($d)) {
        if (!empty($d['username'])) { $name = (string)$d['username']; }
        elseif (!empty($d['user']['username'])) { $name = (string)$d['user']['username']; }
    }
    if (($cookies['_auth'] ?? '') !== '1' && !$hasUser) {
        pin_fail('login: Pinterest nao confirmou a sessao. Tente de novo.');
    }
    pin_state_save(array('user' => $name, 'at' => time(), 'cookies' => $cookies));
    pin_emit('login', array(), '', array('t' => $t, 'u' => array('us' => $name)));
    break;
}

case 'qr': {
    // PNG of the active QR login code, small enough for a MIDP screen. The
    // image is generated locally (phpqrcode + GD); the QR URL contains the
    // short-lived Pinterest login token and must not be sent to a third party.
    $state = pin_state_load();
    if (!is_array($state) || empty($state['qr_token'])) {
        pin_fail('qr: nenhum codigo ativo; comece de novo.');
    }
    if (!empty($state['qr_at']) && (time() - (int)$state['qr_at']) > PIN_QR_TTL) {
        pin_fail('qr: codigo expirado; gere um novo.');
    }
    header('Content-Type: image/png');
    header('Cache-Control: no-store');
    // phpqrcode emits PHP 8.2+ deprecation notices; never let them corrupt PNG.
    $old = error_reporting(0);
    require_once __DIR__ . '/lib/phpqrcode/phpqrcode.php';
    QRcode::png(pin_qr_url($state['qr_token']), false, QR_ECLEVEL_L, 4, 2);
    error_reporting($old);
    exit;
}

case 'qrstart': {
    // Cross-device login. The proxy asks Pinterest for a QR token and returns
    // the URL the phone should open/scan. No password or CAPTCHA is involved.
    // A fresh session token is created here so the client can ask for the QR
    // image and poll before Pinterest knows the account name.
    $t = pin_new_token();
    pin_set_token($t);
    $page = pin_http_request('https://www.pinterest.com/login/', 'GET', array(), array(
        'Accept: text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
    ));
    if ($page['body'] === false || $page['code'] >= 400) {
        pin_fail('qr: nao foi possivel abrir o Pinterest. Tente de novo.');
    }
    $cookies = $page['cookies'];
    if (($cookies['csrftoken'] ?? '') === '') {
        pin_fail('qr: Pinterest nao retornou o token de seguranca. Tente de novo.');
    }

    $res = pin_resource_post('ApiResource', array('url' => '/v3/qr_auth/'), $cookies);
    $json = json_decode((string)$res['body'], true);
    $rr = (is_array($json) && isset($json['resource_response'])) ? $json['resource_response'] : array();
    $token = (string)($rr['data']['qr_token'] ?? '');
    if (($rr['status'] ?? '') !== 'success' || $token === '') {
        pin_fail('qr: ' . pin_login_error($rr, $res['code']));
    }

    $state = pin_state_load();
    if (!is_array($state)) { $state = array(); }
    $state['qr_token'] = $token;
    $state['qr_at'] = time();
    $state['qr_cookies'] = $cookies;
    pin_state_save($state);

    $url = pin_qr_url($token);
    pin_emit('qr', array(), '', array('t' => $t, 'qr' => array(
        'token' => $token,
        'url' => $url,
        'status' => 'unscanned',
        'expires' => time() + PIN_QR_TTL,
    )));
    break;
}

case 'qrpoll': {
    // Polled by the client after showing the QR code. When the phone confirms,
    // exchange the token for an authenticated cookie jar and save it.
    $state = pin_state_load();
    if (!is_array($state)) { $state = array(); }
    $stored = (string)($state['qr_token'] ?? '');
    $token = trim((string)($_GET['token'] ?? $stored));
    if ($stored === '' || $token === '') {
        pin_fail('qr: nenhum codigo ativo; comece de novo.');
    }
    if (!hash_equals($stored, $token)) {
        pin_fail('qr: codigo invalido.');
    }

    if (!empty($state['qr_at']) && (time() - (int)$state['qr_at']) > PIN_QR_TTL) {
        unset($state['qr_token'], $state['qr_at'], $state['qr_cookies']);
        pin_state_save($state);
        pin_fail('qr: codigo expirado; gere um novo.');
    }

    $cookies = (isset($state['qr_cookies']) && is_array($state['qr_cookies']))
        ? $state['qr_cookies'] : array();

    $res = pin_resource_post('ApiResource', array(
        'url' => '/v3/qr_auth/status/',
        'data' => array('qr_token' => $token),
    ), $cookies);
    $json = json_decode((string)$res['body'], true);
    $rr = (is_array($json) && isset($json['resource_response'])) ? $json['resource_response'] : array();
    if (($rr['status'] ?? '') !== 'success') {
        pin_fail('qr: ' . pin_login_error($rr, $res['code']));
    }

    $status = (string)($rr['data']['status'] ?? 'unscanned');
    if ($status !== 'authenticated') {
        pin_emit('qr', array(), '', array('qr' => array(
            'token' => $token,
            'url' => pin_qr_url($token),
            'status' => $status,
            'expires' => (int)($state['qr_at'] ?? time()) + PIN_QR_TTL,
        )));
        break;
    }

    $res = pin_resource_post('ApiResource', array(
        'url' => '/v3/login/qr_auth/',
        'data' => array('qr_token' => $token),
    ), $cookies);
    $json = json_decode((string)$res['body'], true);
    $rr = (is_array($json) && isset($json['resource_response'])) ? $json['resource_response'] : array();
    if (($rr['status'] ?? '') !== 'success') {
        pin_fail('qr: ' . pin_login_error($rr, $res['code']));
    }

    $name = (string)($state['user'] ?? '');
    $d = $rr['data'] ?? array();
    $hasUser = is_array($d) && (!empty($d['user']['id']) || !empty($d['user']['username'])
        || !empty($d['username']) || !empty($d['id']));
    if (is_array($d)) {
        if (!empty($d['username'])) { $name = (string)$d['username']; }
        elseif (!empty($d['user']['username'])) { $name = (string)$d['user']['username']; }
    }
    if (($res['cookies']['_auth'] ?? '') !== '1' && !$hasUser && $name === '') {
        pin_fail('qr: Pinterest confirmou o QR code, mas nao devolveu a sessao. Tente de novo.');
    }
    if ($name === '') { $name = 'qr'; }

    $state['user'] = $name;
    $state['at'] = time();
    $state['cookies'] = $res['cookies'];
    unset($state['qr_token'], $state['qr_at'], $state['qr_cookies']);
    pin_state_save($state);
    pin_emit('login', array(), '', array('t' => pin_request_token(), 'u' => array('us' => $name)));
    break;
}

case 'logout': {
    pin_state_clear();
    pin_emit('logout', array(), '');
    break;
}

case 'me': {
    // Authenticated profile; guests get a stub explaining they must log in.
    $u = pin_logged_user();
    if ($u === '') {
        pin_emit('user', array(), '', array('u' => pin_guest_profile('Entre para ver seu perfil.')));
        break;
    }
    try {
        $rr = pin_api('UserResource', 'www/[username].js', array('username' => $u));
    } catch (Throwable $e) {
        pin_state_clear();
        pin_emit('user', array(), '', array('u' => pin_guest_profile('Sessao expirada. Entre de novo.')));
        break;
    }
    $d = $rr['data'] ?? array();
    if (!is_array($d) || empty($d['username'])) {
        pin_state_clear();
        pin_emit('user', array(), '', array('u' => pin_guest_profile('Sessao expirada. Entre de novo.')));
        break;
    }
    pin_emit('user', array(), '', array('u' => array(
        'us' => (string)$d['username'],
        'un' => (string)($d['full_name'] ?? ''),
        'ab' => pin_trim($d['about'] ?? '', 300),
        'im' => (string)($d['image_medium_url'] ?? ''),
        'fc' => (int)($d['follower_count'] ?? 0),
        'pc' => (int)($d['pin_count'] ?? 0),
        'bc' => (int)($d['board_count'] ?? 0),
    )));
    break;
}

case 'home': {
    // Logged-in home feed (UserHomefeedResource requires session cookies).
    if (pin_logged_user() === '') {
        pin_emit('pins', array(), '', array('u' => pin_guest_profile('Entre para ver seu feed.')));
        break;
    }
    $items = array();
    $seen = array();
    $next = $bm;
    $tries = 0;
    $expired = false;
    while (count($items) < $n && $tries < 6) {
        $tries++;
        try {
            $options = array(
                'page_size' => (int)$n,
                'field_set_key' => 'mobile_grid_item',
            );
            if ($next !== '') { $options['bookmarks'] = array($next); }
            $rr = pin_api('UserHomefeedResource', 'www/index.js', $options);
        } catch (Throwable $e) {
            $expired = true;
            break;
        }
        $data = $rr['data'] ?? array();
        foreach ($data as $p) {
            if (!is_array($p)) { continue; }
            $rid = pin_numeric_id($p);
            if ($rid !== '' && isset($seen[$rid])) { continue; }
            if ($rid !== '') { $seen[$rid] = true; }
            $items[] = pin_compact_pin($p);
        }
        $next = (string)($rr['bookmark'] ?? '');
        if ($next === '' || $next === '-end-' || count($data) === 0) { break; }
    }
    if ($expired && count($items) === 0) {
        pin_emit('pins', array(), '', array('u' => pin_guest_profile('Sessao expirada. Entre de novo.')));
        break;
    }
    // Include the account name so the client can tell an empty feed apart from
    // an expired session without another round trip.
    pin_emit('pins', $items, $next, array(
        'u' => array('us' => pin_logged_user()),
    ));
    break;
}

default:
    pin_fail('unknown op (see file header for the endpoint list)');
}

$output = ob_get_clean();
if (!$no_cache) { pin_cache_put($cache_key, $output); }
echo $output;