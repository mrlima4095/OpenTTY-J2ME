<?php
/**
 * youtube.php — compact YouTube search proxy for J2ME clients (CLDC/MIDP devices).
 *
 * S60Tube's own search backend frequently answers 500 "Search failed" or an empty
 * JSON array, so MIDPlay cannot rely on it for YouTube searches. This endpoint
 * reads YouTube's public search page server-side, extracts ytInitialData and
 * returns only the video rows in the same compact shape S60Tube's JSON search
 * uses (so old clients parse a few KB instead of YouTube's 1.5 MB HTML).
 *
 *   GET ?q=<text>[&region=<country>]
 *     → {"ok":1,"r":[{"type":"video","videoId":...,"title":...,"author":...,
 *       "authorId":...,"viewCountText":...,"publishedText":...,
 *       "thumbnailOverlays":[{"type":"ThumbnailOverlayTimeStatus","text":...}]}],
 *       "nx":"<opaque continuation id>"}
 *
 *   GET ?cont=<opaque id>
 *     Continues the previous search using YouTube's continuation token.
 *
 *   Failure → {"ok":0,"e":"..."} with HTTP 200 so J2ME clients see one message.
 * Results are cached on disk (stale entries are kept as a last resort).
 */

header('Content-Type: application/json; charset=utf-8');
header('Cache-Control: no-store');
@set_time_limit(60);

const YT_UA = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';
const YT_CACHE_TTL = 300;
const YT_STALE_TTL = 86400;
const YT_RATE_LIMIT = 60;

function yt_fail($msg) {
    echo json_encode(array('ok' => 0, 'e' => (string)$msg));
    exit;
}

function yt_rate_limit() {
    $ip = isset($_SERVER['REMOTE_ADDR']) ? $_SERVER['REMOTE_ADDR'] : 'cli';
    $dir = sys_get_temp_dir() . '/ytsrl';
    if (!is_dir($dir)) { @mkdir($dir, 0777, true); }
    $file = $dir . '/' . md5($ip) . '.json';
    $now = time();
    $window = is_file($file) ? json_decode((string)@file_get_contents($file), true) : array();
    if (!is_array($window)) { $window = array(); }
    $window = array_values(array_filter($window, function ($t) use ($now) { return $t > $now - 60; }));
    if (count($window) >= YT_RATE_LIMIT) { yt_fail('rate limited'); }
    $window[] = $now;
    @file_put_contents($file, json_encode($window));
}

function yt_cache_path($key) {
    return sys_get_temp_dir() . '/ytsearchcache/' . md5($key) . '.json';
}

function yt_cache_get($key, $maxAge) {
    $file = yt_cache_path($key);
    if (is_file($file) && (time() - filemtime($file)) <= $maxAge) {
        $raw = @file_get_contents($file);
        if ($raw !== false) { return $raw; }
    }
    return null;
}

function yt_cache_put($key, $raw) {
    $dir = sys_get_temp_dir() . '/ytsearchcache';
    if (!is_dir($dir)) { @mkdir($dir, 0777, true); }
    @file_put_contents($dir . '/' . md5($key) . '.json', $raw);
}

function yt_fetch($url, $postJson = null, $accept = 'text/html') {
    $ch = curl_init($url);
    curl_setopt($ch, CURLOPT_RETURNTRANSFER, true);
    curl_setopt($ch, CURLOPT_FOLLOWLOCATION, true);
    curl_setopt($ch, CURLOPT_CONNECTTIMEOUT, 10);
    curl_setopt($ch, CURLOPT_TIMEOUT, 30);
    curl_setopt($ch, CURLOPT_USERAGENT, YT_UA);
    curl_setopt($ch, CURLOPT_HTTPHEADER, array('Accept: ' . $accept));
    if ($postJson !== null) {
        curl_setopt($ch, CURLOPT_POST, true);
        curl_setopt($ch, CURLOPT_POSTFIELDS, $postJson);
        curl_setopt($ch, CURLOPT_HTTPHEADER, array(
            'Content-Type: application/json',
            'Accept: application/json'
        ));
    }
    $body = curl_exec($ch);
    $code = (int)curl_getinfo($ch, CURLINFO_RESPONSE_CODE);
    curl_close($ch);
    if ($body === false || $code < 200 || $code >= 300) { return null; }
    return $body;
}

function yt_text($node) {
    if (!is_array($node)) { return ''; }
    if (isset($node['simpleText'])) { return trim((string)$node['simpleText']); }
    if (isset($node['runs']) && is_array($node['runs'])) {
        $out = '';
        foreach ($node['runs'] as $run) {
            if (isset($run['text'])) { $out .= (string)$run['text']; }
        }
        return trim($out);
    }
    return '';
}

function yt_channel_id($node) {
    if (!isset($node['runs']) || !is_array($node['runs'])) { return ''; }
    foreach ($node['runs'] as $run) {
        $id = isset($run['navigationEndpoint']['browseEndpoint']['browseId'])
            ? (string)$run['navigationEndpoint']['browseEndpoint']['browseId'] : '';
        if (strlen($id) > 0) { return $id; }
    }
    return '';
}

/** Converts one YouTube videoRenderer into S60Tube's compact JSON video row. */
function yt_video_row($vr) {
    $id = isset($vr['videoId']) ? (string)$vr['videoId'] : '';
    if (!preg_match('/^[A-Za-z0-9_-]{11}$/', $id)) { return null; }
    $title = yt_text(isset($vr['title']) ? $vr['title'] : null);
    $owner = isset($vr['ownerText']) ? $vr['ownerText'] : (isset($vr['longBylineText']) ? $vr['longBylineText'] : null);
    $author = yt_text($owner);
    $authorId = yt_channel_id($owner);
    if ($authorId === '') {
        $authorId = yt_channel_id(isset($vr['longBylineText']) ? $vr['longBylineText'] : null);
    }
    $duration = yt_text(isset($vr['lengthText']) ? $vr['lengthText'] : null);
    $views = yt_text(isset($vr['viewCountText']) ? $vr['viewCountText'] : null);
    if ($views === '' && isset($vr['shortViewCountText'])) {
        $views = yt_text($vr['shortViewCountText']);
    }
    $published = yt_text(isset($vr['publishedTimeText']) ? $vr['publishedTimeText'] : null);
    $row = array(
        'type' => 'video',
        'videoId' => $id,
        'title' => $title === '' ? $id : $title,
        'author' => $author,
        'authorId' => $authorId,
        'viewCountText' => $views,
        'publishedText' => $published,
        'thumbnailOverlays' => array()
    );
    if ($duration !== '') {
        $row['thumbnailOverlays'][] = array(
            'type' => 'ThumbnailOverlayTimeStatus',
            'text' => $duration
        );
    }
    return $row;
}

/** Collects videoRenderer rows and the next continuation token from YouTube JSON. */
function yt_collect($data, &$rows, &$token) {
    if (!is_array($data)) { return; }
    if (isset($data['videoRenderer'])) {
        $row = yt_video_row($data['videoRenderer']);
        if ($row !== null) { $rows[] = $row; }
    }
    if (isset($data['continuationItemRenderer']['continuationEndpoint']['continuationCommand']['token'])) {
        $candidate = (string)$data['continuationItemRenderer']['continuationEndpoint']['continuationCommand']['token'];
        if ($candidate !== '') { $token = $candidate; }
    }
    foreach ($data as $value) {
        if (is_array($value)) { yt_collect($value, $rows, $token); }
    }
}

/**
 * Reads the public Web client key/version from YouTube's own page. This is the
 * same public config any browser receives; it is never hardcoded in this file.
 */
function yt_innertube_config($html) {
    $key = '';
    $version = '';
    if (preg_match('/"INNERTUBE_API_KEY":"([^"]+)"/', $html, $m)) { $key = $m[1]; }
    if (preg_match('/"INNERTUBE_CLIENT_VERSION":"([^"]+)"/', $html, $m)) { $version = $m[1]; }
    if ($key === '' || $version === '') { return null; }
    return array('key' => $key, 'version' => $version);
}

/** Stores a YouTube continuation token behind a short opaque id for the client. */
function yt_save_cont($token, $query, $region, $cfg) {
    $id = substr(md5($token . '|' . microtime(true) . '|' . mt_rand()), 0, 20);
    $dir = sys_get_temp_dir() . '/ytsearchcont';
    if (!is_dir($dir)) { @mkdir($dir, 0777, true); }
    @file_put_contents($dir . '/' . $id . '.json', json_encode(array(
        'token' => $token, 'q' => $query, 'region' => $region,
        'key' => $cfg['key'], 'version' => $cfg['version'], 'at' => time()
    )));
    return $id;
}

function yt_load_cont($id) {
    if (!preg_match('/^[a-f0-9]{20}$/', $id)) { return null; }
    $file = sys_get_temp_dir() . '/ytsearchcont/' . $id . '.json';
    if (!is_file($file)) { return null; }
    $data = json_decode((string)@file_get_contents($file), true);
    if (!is_array($data) || !isset($data['token']) || (time() - (int)$data['at']) > YT_STALE_TTL) {
        return null;
    }
    return $data;
}

yt_rate_limit();

$contId = trim((string)($_GET['cont'] ?? ''));
$state = $contId !== '' ? yt_load_cont($contId) : null;
if ($contId !== '' && $state === null) { yt_fail('expired continuation'); }

$query = $state !== null ? (string)$state['q'] : trim((string)($_GET['q'] ?? ''));
$region = $state !== null ? (string)$state['region'] : strtoupper(trim((string)($_GET['region'] ?? '')));
if ($query === '' || strlen($query) > 150) { yt_fail('Missing or invalid query'); }
if ($region !== '' && !preg_match('/^[A-Z]{2}$/', $region)) { $region = ''; }

$cacheKey = 'search|' . $query . '|' . $region . '|' . $contId;
$cached = yt_cache_get($cacheKey, YT_CACHE_TTL);
if ($cached !== null) { echo $cached; exit; }

$rows = array();
$nextToken = '';
$cfg = null;
if ($state !== null) {
    $cfg = array('key' => (string)($state['key'] ?? ''), 'version' => (string)($state['version'] ?? ''));
    if ($cfg['key'] === '' || $cfg['version'] === '') {
        $cfg = yt_innertube_config((string)yt_fetch('https://www.youtube.com/results?search_query=' . rawurlencode($query)));
    }
} else {
    $url = 'https://www.youtube.com/results?search_query=' . rawurlencode($query);
    if ($region !== '') { $url .= '&gl=' . $region; }
    $html = yt_fetch($url);
    if ($html !== null) {
        $cfg = yt_innertube_config($html);
        if (preg_match('/ytInitialData\s*=\s*(\{.*?\});\s*<\/script>/s', $html, $m)) {
            $data = json_decode($m[1], true);
            if (is_array($data)) { yt_collect($data, $rows, $nextToken); }
        }
    }
}

if ($state !== null && $cfg !== null) {
    $body = json_encode(array(
        'context' => array('client' => array('clientName' => 'WEB', 'clientVersion' => $cfg['version'], 'hl' => 'en')),
        'continuation' => $state['token']
    ));
    $response = yt_fetch('https://www.youtube.com/youtubei/v1/search?key=' . rawurlencode($cfg['key']), $body, 'application/json');
    if ($response !== null) {
        $data = json_decode($response, true);
        if (is_array($data)) { yt_collect($data, $rows, $nextToken); }
    }
}

if (count($rows) === 0) {
    $stale = yt_cache_get($cacheKey, YT_STALE_TTL);
    if ($stale !== null) { echo $stale; exit; }
    yt_fail('YouTube search is unavailable');
}

$raw = json_encode(array(
    'ok' => 1,
    'r' => $rows,
    'nx' => ($nextToken !== '' && $cfg !== null) ? yt_save_cont($nextToken, $query, $region, $cfg) : ''
));
yt_cache_put($cacheKey, $raw);
echo $raw;
