<?php
/**
 * bsky.php — Bluesky (AT Protocol) JSON proxy for J2ME clients.
 *
 * Public (no auth): searchusers, searchposts, profile, authorfeed, post, resolve.
 * Auth (needs t=session token stored server-side): login, logout, me, timeline,
 * like, unlike, repost, unrepost, follow, unfollow, createpost, deletepost, saveprofile.
 *
 * Sessions are keyed by an opaque 32-char token "t" (same model as pinterest.php),
 * stored in <tmp>/bskyses/<sha256(token)>.json. The stored session contains the
 * Bluesky accessJwt/refreshJwt/did/handle. Passwords are never stored.
 */
header('Content-Type: application/json; charset=utf-8');
header('Cache-Control: no-store');

const BSKY_UA = 'MIDPlay/1.0 (J2ME; Bluesky proxy)';
const BSKY_PUBLIC = 'https://api.bsky.app';
const BSKY_API = 'https://bsky.social';
const BSKY_CACHE_TTL = 300;
const BSKY_RATE_LIMIT = 90;

function bsky_fail($msg, $http = 200) {
    http_response_code($http);
    echo json_encode(array('ok' => 0, 'e' => (string)$msg));
    exit;
}
function bsky_token() {
    if (isset($GLOBALS['bsky_token'])) return $GLOBALS['bsky_token'];
    $t = '';
    foreach (array($_GET['t'] ?? '', $_POST['t'] ?? '', $_SERVER['HTTP_X_BSKY_SESSION_TOKEN'] ?? '') as $v) {
        if ($v !== '') { $t = (string)$v; break; }
    }
    $t = strtolower(preg_replace('/[^A-Fa-f0-9]/', '', $t));
    if (strlen($t) !== 32) $t = '';
    $GLOBALS['bsky_token'] = $t;
    return $t;
}
function bsky_set_token($t) { $GLOBALS['bsky_token'] = strtolower((string)$t); }
function bsky_new_token() { return bin2hex(random_bytes(16)); }
function bsky_state_dir() { $d = sys_get_temp_dir() . '/bskyses'; if (!is_dir($d)) { @mkdir($d, 0700, true); @chmod($d, 0700); } return $d; }
function bsky_state_file() { $t = bsky_token(); return $t === '' ? null : bsky_state_dir() . '/' . hash('sha256', $t) . '.json'; }
function bsky_state_load() {
    $f = bsky_state_file(); if ($f === null || !is_file($f)) return null;
    $j = json_decode((string)@file_get_contents($f), true); return is_array($j) ? $j : null;
}
function bsky_state_save($arr) {
    $f = bsky_state_file(); if ($f === null) return;
    @file_put_contents($f, json_encode($arr), LOCK_EX); @chmod($f, 0600);
}
function bsky_state_clear() { $f = bsky_state_file(); if ($f !== null) @unlink($f); }
function bsky_param($name, $default = '') {
    if (isset($_GET[$name])) return $_GET[$name];
    if (isset($_POST[$name])) return $_POST[$name];
    if (!isset($GLOBALS['bsky_raw'])) {
        $raw = array(); $body = (string)@file_get_contents('php://input');
        if ($body !== '') { $j = json_decode($body, true); if (is_array($j)) $raw = $j; else parse_str($body, $raw); }
        $GLOBALS['bsky_raw'] = $raw;
    }
    return array_key_exists($name, $GLOBALS['bsky_raw']) ? $GLOBALS['bsky_raw'][$name] : $default;
}
function bsky_rate_limit() {
    $token = bsky_token();
    $key = $token !== '' ? 't:' . $token : 'ip:' . ($_SERVER['REMOTE_ADDR'] ?? 'cli');
    $dir = sys_get_temp_dir() . '/bskyrl'; if (!is_dir($dir)) @mkdir($dir, 0777, true);
    $file = $dir . '/' . md5($key) . '.json'; $now = time(); $window = array();
    if (is_file($file)) { $window = json_decode(@file_get_contents($file), true); if (!is_array($window)) $window = array(); }
    $window = array_values(array_filter($window, function ($x) use ($now) { return $x > $now - 60; }));
    if (count($window) >= BSKY_RATE_LIMIT) { header('Retry-After: 60'); bsky_fail('rate limited', 429); }
    $window[] = $now; @file_put_contents($file, json_encode($window));
}
function bsky_cache_get($key) {
    $file = sys_get_temp_dir() . '/bskycache/' . md5($key) . '.json';
    if (is_file($file) && (time() - filemtime($file)) < BSKY_CACHE_TTL) { $d = @file_get_contents($file); if ($d !== false) return $d; }
    return null;
}
function bsky_cache_put($key, $data) {
    $dir = sys_get_temp_dir() . '/bskycache'; if (!is_dir($dir)) @mkdir($dir, 0777, true);
    @file_put_contents($dir . '/' . md5($key) . '.json', $data);
}
function bsky_http($url, $method = 'GET', $headers = array(), $body = null, $timeout = 25) {
    $send = array_merge(array('User-Agent: ' . BSKY_UA, 'Accept: application/json'), $headers);
    $opts = array(
        CURLOPT_URL => $url, CURLOPT_RETURNTRANSFER => true, CURLOPT_FOLLOWLOCATION => true,
        CURLOPT_MAXREDIRS => 5, CURLOPT_TIMEOUT => $timeout, CURLOPT_CONNECTTIMEOUT => 10,
        CURLOPT_ENCODING => '', CURLOPT_HTTPHEADER => $send,
    );
    if ($method === 'POST') { $opts[CURLOPT_POST] = true; $opts[CURLOPT_POSTFIELDS] = $body === null ? '' : $body; }
    $ch = curl_init(); curl_setopt_array($ch, $opts);
    $raw = curl_exec($ch); $code = (int)curl_getinfo($ch, CURLINFO_HTTP_CODE); $err = (string)curl_error($ch); curl_close($ch);
    return array('body' => $raw, 'code' => $code, 'error' => $err);
}
function bsky_json($url, $method='GET', $headers=array(), $body=null) {
    $r = bsky_http($url, $method, $headers, $body);
    $j = json_decode((string)$r['body'], true);
    return array('json' => is_array($j) ? $j : null, 'code' => $r['code'], 'raw' => $r['body']);
}
function bsky_public_get($xrpc, $params) {
    $url = BSKY_PUBLIC . '/xrpc/' . $xrpc . '?' . http_build_query($params);
    return bsky_json($url);
}
function bsky_trim($s, $max) {
    $s = trim(preg_replace('/\s+/u', ' ', (string)$s));
    if (function_exists('mb_strlen')) return mb_strlen($s) > $max ? mb_substr($s, 0, $max) . '...' : $s;
    return strlen($s) > $max ? substr($s, 0, $max) . '...' : $s;
}
function bsky_num($n) {
    $n = (int)$n;
    if ($n >= 1000000) return round($n/1000000,1).'M';
    if ($n >= 1000) return round($n/1000,1).'K';
    return (string)$n;
}
function bsky_img($url) {
    if (!$url) return '';
    // route through opentty image proxy so old MIDP devices can fetch it
    return 'http://opentty.fun/proxy.php?url=' . $url;
}
function bsky_profile_compact($p) {
    if (!is_array($p)) return null;
    $viewer = is_array($p['viewer'] ?? null) ? $p['viewer'] : array();
    return array(
        'did' => (string)($p['did'] ?? ''),
        'h' => (string)($p['handle'] ?? ''),
        'dn' => bsky_trim($p['displayName'] ?? '', 60),
        'de' => bsky_trim($p['description'] ?? '', 300),
        'av' => bsky_img((string)($p['avatar'] ?? '')),
        'bn' => bsky_img((string)($p['banner'] ?? '')),
        'fc' => (int)($p['followersCount'] ?? 0),
        'fg' => (int)($p['followsCount'] ?? 0),
        'pc' => (int)($p['postsCount'] ?? 0),
        'mf' => (string)($viewer['following'] ?? ''),
        'lb' => '',
    );
}
function bsky_post_compact($item) {
    // item can be a feed view {post:...} or a post view
    $p = isset($item['post']) && is_array($item['post']) ? $item['post'] : $item;
    if (!is_array($p)) return null;
    $author = is_array($p['author'] ?? null) ? $p['author'] : array();
    $record = is_array($p['record'] ?? null) ? $p['record'] : array();
    $text = bsky_trim($record['text'] ?? '', 500);
    $uri = (string)($p['uri'] ?? '');
    $rkey = '';
    if ($uri !== '' && preg_match('#/([^/]+)$#', $uri, $m)) $rkey = $m[1];
    $images = array();
    $embed = is_array($p['embed'] ?? null) ? $p['embed'] : array();
    $imgs = array();
    if (isset($embed['images']) && is_array($embed['images'])) $imgs = $embed['images'];
    elseif (isset($embed['media']['images']) && is_array($embed['media']['images'])) $imgs = $embed['media']['images'];
    foreach ($imgs as $img) {
        if (!is_array($img)) continue;
        $thumb = (string)($img['thumb'] ?? ($img['fullsize'] ?? ''));
        $full = (string)($img['fullsize'] ?? ($img['thumb'] ?? ''));
        if ($thumb !== '' || $full !== '') $images[] = array('t' => bsky_img($thumb), 'f' => bsky_img($full), 'a' => bsky_trim($img['alt'] ?? '', 120));
        if (count($images) >= 4) break;
    }
    $viewer = is_array($p['viewer'] ?? null) ? $p['viewer'] : array();
    return array(
        'uri' => $uri,
        'cid' => (string)($p['cid'] ?? ''),
        'rk' => $rkey,
        'au' => (string)($author['handle'] ?? ''),
        'dn' => bsky_trim($author['displayName'] ?? ($author['handle'] ?? ''), 60),
        'av' => bsky_img((string)($author['avatar'] ?? '')),
        'tx' => $text,
        'dt' => (string)($record['createdAt'] ?? ($p['indexedAt'] ?? '')),
        'lk' => (int)($p['likeCount'] ?? 0),
        'rp' => (int)($p['repostCount'] ?? 0),
        're' => (int)($p['replyCount'] ?? 0),
        'im' => $images,
        'myLike' => (string)($viewer['like'] ?? ''),
        'myRp' => (string)($viewer['repost'] ?? ''),
    );
}

function bsky_require_login() {
    $s = bsky_state_load();
    if (!is_array($s) || empty($s['accessJwt']) || empty($s['did'])) bsky_fail('entre na sua conta do Bluesky primeiro');
    return $s;
}
function bsky_auth_headers($s) {
    return array('Authorization: Bearer ' . $s['accessJwt'], 'Content-Type: application/json');
}
function bsky_refresh($s) {
    if (empty($s['refreshJwt'])) return $s;
    $r = bsky_json(BSKY_API . '/xrpc/com.atproto.server.refreshSession', 'POST', array('Authorization: Bearer ' . $s['refreshJwt']));
    $j = $r['json'];
    if (is_array($j) && !empty($j['accessJwt'])) {
        $s['accessJwt'] = $j['accessJwt'];
        $s['refreshJwt'] = $j['refreshJwt'] ?? $s['refreshJwt'];
        $s['did'] = $j['did'] ?? $s['did'];
        $s['handle'] = $j['handle'] ?? $s['handle'];
        bsky_state_save($s);
    }
    return $s;
}
function bsky_authed_get($xrpc, $params) {
    $s = bsky_require_login();
    $url = BSKY_API . '/xrpc/' . $xrpc . '?' . http_build_query($params);
    $r = bsky_json($url, 'GET', bsky_auth_headers($s));
    if ($r['code'] == 401) {
        $s = bsky_refresh($s);
        $r = bsky_json($url, 'GET', bsky_auth_headers($s));
    }
    return array('r' => $r, 's' => $s);
}
function bsky_authed_post($xrpc, $payload) {
    $s = bsky_require_login();
    $url = BSKY_API . '/xrpc/' . $xrpc;
    $body = json_encode($payload, JSON_UNESCAPED_SLASHES);
    $r = bsky_json($url, 'POST', bsky_auth_headers($s), $body);
    if ($r['code'] == 401) {
        $s = bsky_refresh($s);
        $r = bsky_json($url, 'POST', bsky_auth_headers($s), $body);
    }
    return array('r' => $r, 's' => $s);
}

function bsky_emit($k, $items, $next='', $extra=array()) {
    $out = array_merge(array('ok'=>1,'k'=>$k,'it'=>array_values($items),'nx'=>(string)$next), $extra);
    echo json_encode($out); exit;
}

bsky_rate_limit();
$op = isset($_GET['op']) ? (string)$_GET['op'] : '';
$n = isset($_GET['n']) ? (int)$_GET['n'] : 20;
if ($n < 1) $n = 20; if ($n > 50) $n = 50;
$cursor = isset($_GET['c']) ? (string)$_GET['c'] : '';
$no_cache = in_array($op, array('login','logout','me','timeline','like','unlike','repost','unrepost','follow','unfollow','createpost','deletepost','saveprofile','authorfeed','post'), true) || bsky_token() !== '';
$cache_key = $_SERVER['QUERY_STRING'] ?? $op;
$cached = $no_cache ? null : bsky_cache_get($cache_key);
if ($cached !== null) { echo $cached; exit; }
ob_start();
switch ($op) {
case 'searchusers': {
    $q = trim((string)($_GET['q'] ?? '')); if ($q === '') bsky_fail('missing q');
    $params = array('q'=>$q,'limit'=>$n); if ($cursor!=='') $params['cursor']=$cursor;
    $r = bsky_public_get('app.bsky.actor.searchActors', $params);
    $j = $r['json']; if (!is_array($j)) bsky_fail('bluesky request failed');
    $items=array(); foreach (($j['actors'] ?? array()) as $a) { $c=bsky_profile_compact($a); if($c) $items[]=$c; }
    bsky_emit('profiles', $items, $j['cursor'] ?? '');
    break;
}
case 'searchposts': {
    $q = trim((string)($_GET['q'] ?? '')); if ($q === '') bsky_fail('missing q');
    $params = array('q'=>$q,'limit'=>$n,'sort'=>'latest'); if ($cursor!=='') $params['cursor']=$cursor;
    $r = bsky_public_get('app.bsky.feed.searchPosts', $params);
    $j = $r['json']; if (!is_array($j)) bsky_fail('bluesky request failed');
    $items=array(); foreach (($j['posts'] ?? array()) as $p) { $c=bsky_post_compact($p); if($c) $items[]=$c; }
    bsky_emit('posts', $items, $j['cursor'] ?? '');
    break;
}
case 'profile': {
    $actor = trim((string)($_GET['actor'] ?? '')); if ($actor==='') bsky_fail('missing actor');
    $tok = bsky_token();
    if ($tok !== '' && bsky_state_load()) {
        $ar = bsky_authed_get('app.bsky.actor.getProfile', array('actor'=>$actor)); $j=$ar['r']['json'];
    } else {
        $r = bsky_public_get('app.bsky.actor.getProfile', array('actor'=>$actor)); $j=$r['json'];
    }
    if(!is_array($j) || empty($j['handle'])) bsky_fail('profile not found');
    bsky_emit('profile', array(), '', array('u'=>bsky_profile_compact($j)));
    break;
}
case 'resolve': { // handle -> did
    $handle = trim((string)($_GET['handle'] ?? '')); if($handle==='') bsky_fail('missing handle');
    $r = bsky_public_get('com.atproto.identity.resolveHandle', array('handle'=>$handle));
    $j=$r['json']; if(!is_array($j)||empty($j['did'])) bsky_fail('not found');
    bsky_emit('resolve', array(), '', array('did'=>$j['did']));
    break;
}
case 'authorfeed': {
    $actor = trim((string)($_GET['actor'] ?? '')); if ($actor==='') bsky_fail('missing actor');
    $params = array('actor'=>$actor,'limit'=>$n,'filter'=>'posts_no_replies');
    if ($cursor!=='') $params['cursor']=$cursor;
    // use auth endpoint if logged in so viewer state comes through
    $tok = bsky_token();
    if ($tok !== '' && bsky_state_load()) {
        $ar = bsky_authed_get('app.bsky.feed.getAuthorFeed', $params); $j=$ar['r']['json'];
    } else {
        $r = bsky_public_get('app.bsky.feed.getAuthorFeed', $params); $j=$r['json'];
    }
    if(!is_array($j)) bsky_fail('bluesky request failed');
    $items=array(); foreach (($j['feed'] ?? array()) as $p) { $c=bsky_post_compact($p); if($c) $items[]=$c; }
    bsky_emit('posts', $items, $j['cursor'] ?? '');
    break;
}
case 'post': {
    $uri = trim((string)($_GET['uri'] ?? ''));
    if ($uri === '') {
        // allow actor+rkey form
        $actor = trim((string)($_GET['actor'] ?? '')); $rkey = trim((string)($_GET['rkey'] ?? ''));
        if ($actor!=='' && $rkey!=='') {
            // resolve actor to did if handle
            $did = $actor;
            if (strpos($actor, 'did:') !== 0) {
                $rr = bsky_public_get('com.atproto.identity.resolveHandle', array('handle'=>$actor));
                $did = is_array($rr['json']) ? (string)($rr['json']['did'] ?? '') : '';
            }
            if ($did==='') bsky_fail('could not resolve handle');
            $uri = 'at://'.$did.'/app.bsky.feed.post/'.$rkey;
        } else bsky_fail('missing uri');
    }
    $tok = bsky_token();
    if ($tok !== '' && bsky_state_load()) {
        $ar = bsky_authed_get('app.bsky.feed.getPosts', array('uris'=>array($uri))); $j=$ar['r']['json'];
    } else {
        $r = bsky_public_get('app.bsky.feed.getPosts', array('uris'=>array($uri))); $j=$r['json'];
    }
    if(!is_array($j)) bsky_fail('bluesky request failed');
    $posts = $j['posts'] ?? array();
    if (count($posts) == 0) bsky_fail('post not found');
    bsky_emit('posts', array(bsky_post_compact($posts[0])), '');
    break;
}
case 'login': {
    $id = trim((string)(bsky_param('identifier')));
    $pw = (string)(bsky_param('password'));
    if ($id==='' || $pw==='') bsky_fail('missing credentials');
    $r = bsky_json(BSKY_API . '/xrpc/com.atproto.server.createSession', 'POST', array('Content-Type: application/json'),
        json_encode(array('identifier'=>$id,'password'=>$pw), JSON_UNESCAPED_SLASHES));
    $j = $r['json'];
    if (!is_array($j) || empty($j['accessJwt'])) {
        $msg = is_array($j) ? (string)($j['message'] ?? $j['error'] ?? 'login failed') : 'login failed';
        bsky_fail('login: ' . $msg);
    }
    $t = bsky_new_token(); bsky_set_token($t);
    $state = array('accessJwt'=>$j['accessJwt'], 'refreshJwt'=>$j['refreshJwt'] ?? '', 'did'=>$j['did'] ?? '', 'handle'=>$j['handle'] ?? $id, 'at'=>time());
    bsky_state_save($state);
    bsky_emit('login', array(), '', array('t'=>$t, 'u'=>array('did'=>$state['did'],'h'=>$state['handle'])));
    break;
}
case 'logout': { bsky_state_clear(); bsky_emit('logout', array(), ''); break; }
case 'me': {
    $s = bsky_state_load(); if (!is_array($s) || empty($s['accessJwt'])) { bsky_emit('profile', array(), '', array('u'=>array('h'=>'guest'))); break; }
    $ar = bsky_authed_get('app.bsky.actor.getProfile', array('actor'=>$s['did'])); $j=$ar['r']['json'];
    if (!is_array($j) || empty($j['handle'])) { bsky_emit('profile', array(), '', array('u'=>array('h'=>'guest'))); break; }
    bsky_emit('profile', array(), '', array('u'=>bsky_profile_compact($j), 't'=>bsky_token()));
    break;
}
case 'timeline': {
    $s = bsky_require_login();
    $params = array('limit'=>$n); if($cursor!=='') $params['cursor']=$cursor;
    $ar = bsky_authed_get('app.bsky.feed.getTimeline', $params); $j=$ar['r']['json'];
    if(!is_array($j)) bsky_fail('bluesky request failed');
    $items=array(); foreach (($j['feed'] ?? array()) as $p) { $c=bsky_post_compact($p); if($c) $items[]=$c; }
    bsky_emit('posts', $items, $j['cursor'] ?? '');
    break;
}
case 'like': {
    $s = bsky_require_login(); $uri=(string)bsky_param('uri'); $cid=(string)bsky_param('cid');
    if($uri===''||$cid==='') bsky_fail('missing uri/cid');
    $ar = bsky_authed_post('com.atproto.repo.createRecord', array('repo'=>$s['did'],'collection'=>'app.bsky.feed.like','record'=>array('$type'=>'app.bsky.feed.like','subject'=>array('uri'=>$uri,'cid'=>$cid),'createdAt'=>gmdate('Y-m-d\TH:i:s\Z'))));
    $j=$ar['r']['json']; if(!is_array($j)||empty($j['uri'])) bsky_fail('like failed');
    bsky_emit('ok', array(), '', array('uri'=>$j['uri']));
    break;
}
case 'unlike': {
    $s=bsky_require_login(); $likeUri=(string)bsky_param('likeUri'); if($likeUri==='') bsky_fail('missing likeUri');
    $rkey = preg_replace('#^.*/#','',$likeUri);
    $ar=bsky_authed_post('com.atproto.repo.deleteRecord', array('repo'=>$s['did'],'collection'=>'app.bsky.feed.like','rkey'=>$rkey));
    bsky_emit('ok', array(), ''); break;
}
case 'repost': {
    $s=bsky_require_login(); $uri=(string)bsky_param('uri'); $cid=(string)bsky_param('cid'); if($uri===''||$cid==='') bsky_fail('missing uri/cid');
    $ar=bsky_authed_post('com.atproto.repo.createRecord', array('repo'=>$s['did'],'collection'=>'app.bsky.feed.repost','record'=>array('$type'=>'app.bsky.feed.repost','subject'=>array('uri'=>$uri,'cid'=>$cid),'createdAt'=>gmdate('Y-m-d\TH:i:s\Z'))));
    $j=$ar['r']['json']; if(!is_array($j)||empty($j['uri'])) bsky_fail('repost failed');
    bsky_emit('ok', array(), '', array('uri'=>$j['uri'])); break;
}
case 'unrepost': {
    $s=bsky_require_login(); $rpUri=(string)bsky_param('repostUri'); if($rpUri==='') bsky_fail('missing repostUri');
    $rkey=preg_replace('#^.*/#','',$rpUri);
    bsky_authed_post('com.atproto.repo.deleteRecord', array('repo'=>$s['did'],'collection'=>'app.bsky.feed.repost','rkey'=>$rkey));
    bsky_emit('ok', array(), ''); break;
}
case 'follow': {
    $s=bsky_require_login(); $did=(string)bsky_param('did'); if($did==='') bsky_fail('missing did');
    $ar=bsky_authed_post('com.atproto.repo.createRecord', array('repo'=>$s['did'],'collection'=>'app.bsky.graph.follow','record'=>array('$type'=>'app.bsky.graph.follow','subject'=>$did,'createdAt'=>gmdate('Y-m-d\TH:i:s\Z'))));
    $j=$ar['r']['json']; if(!is_array($j)||empty($j['uri'])) bsky_fail('follow failed');
    bsky_emit('ok', array(), '', array('uri'=>$j['uri'])); break;
}
case 'unfollow': {
    $s=bsky_require_login(); $fu=(string)bsky_param('followUri'); if($fu==='') bsky_fail('missing followUri');
    $rkey=preg_replace('#^.*/#','',$fu);
    bsky_authed_post('com.atproto.repo.deleteRecord', array('repo'=>$s['did'],'collection'=>'app.bsky.graph.follow','rkey'=>$rkey));
    bsky_emit('ok', array(), ''); break;
}
case 'createpost': {
    $s=bsky_require_login(); $text=trim((string)bsky_param('text')); if($text==='') bsky_fail('missing text');
    $ar=bsky_authed_post('com.atproto.repo.createRecord', array('repo'=>$s['did'],'collection'=>'app.bsky.feed.post','record'=>array('$type'=>'app.bsky.feed.post','text'=>$text,'createdAt'=>gmdate('Y-m-d\TH:i:s\Z'))));
    $j=$ar['r']['json']; if(!is_array($j)||empty($j['uri'])) bsky_fail('post failed');
    bsky_emit('ok', array(), '', array('uri'=>$j['uri'])); break;
}
case 'deletepost': {
    $s=bsky_require_login(); $uri=(string)bsky_param('uri'); if($uri==='') bsky_fail('missing uri');
    $rkey=preg_replace('#^.*/#','',$uri);
    bsky_authed_post('com.atproto.repo.deleteRecord', array('repo'=>$s['did'],'collection'=>'app.bsky.feed.post','rkey'=>$rkey));
    bsky_emit('ok', array(), ''); break;
}
case 'saveprofile': {
    $s=bsky_require_login();
    $displayName = (string)bsky_param('displayName');
    $description = (string)bsky_param('description');
    // fetch existing profile record to preserve fields
    $get = bsky_authed_get('com.atproto.repo.getRecord', array('repo'=>$s['did'],'collection'=>'app.bsky.actor.profile','rkey'=>'self'));
    $existing = is_array($get['r']['json']) && isset($get['r']['json']['value']) ? $get['r']['json']['value'] : array();
    $record = is_array($existing) ? $existing : array();
    $record['$type'] = 'app.bsky.actor.profile';
    $record['displayName'] = bsky_trim($displayName, 64);
    $record['description'] = bsky_trim($description, 256);
    $ar=bsky_authed_post('com.atproto.repo.putRecord', array('repo'=>$s['did'],'collection'=>'app.bsky.actor.profile','rkey'=>'self','record'=>$record));
    $j=$ar['r']['json']; if(!is_array($j)||empty($j['uri'])) bsky_fail('profile save failed');
    bsky_emit('ok', array(), ''); break;
}
default:
    bsky_fail('unknown op');
}
$output = ob_get_clean();
if (!$no_cache) bsky_cache_put($cache_key, $output);
echo $output;
