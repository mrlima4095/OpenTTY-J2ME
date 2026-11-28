<?php
/**
 * Small read-only HTTP relay for J2ME clients.
 *
 * Besides forwarding the request it buffers a short-lived disk cache, retries
 * transient upstream failures and always sends Content-Length. The last point
 * matters on old MIDP stacks: a chunked response can be read only partially,
 * which makes JSON endpoints (notably Wattpad's v5 comments) look corrupted.
 */

/** Query strings may arrive as ?url=<encoded> or as ?<absolute URL>. */
$url = isset($_SERVER['QUERY_STRING']) ? $_SERVER['QUERY_STRING'] : '';
if (strpos($url, 'url=') === 0) {
    $url = substr($url, 4);
    $url = urldecode($url);
}
if ($url === '' || $url === false) {
    px_fail('No URL provided', 400);
}
if (!preg_match('#^https?://#i', $url)) {
    $url = 'https://' . $url;
}

$cacheDir = sys_get_temp_dir() . '/midplayproxycache';
$cacheKey = md5($url);
$bodyFile = $cacheDir . '/' . $cacheKey . '.body';
$typeFile = $cacheDir . '/' . $cacheKey . '.type';
$CACHE_TTL = 120;

function px_fail($message, $code) {
    http_response_code($code);
    header('Content-Type: application/json; charset=utf-8');
    echo json_encode(array('error' => (string)$message));
    exit;
}

function px_emit($body, $contentType, $code) {
    if ($contentType === null || $contentType === '') {
        $contentType = 'application/octet-stream';
    }
    header('Content-Type: ' . $contentType);
    // Fixed length avoids chunked encoding, which several MIDP implementations
    // cannot reassemble reliably.
    header('Content-Length: ' . strlen($body));
    header('Connection: close');
    http_response_code($code);
    echo $body;
    exit;
}

function px_serve_cache($bodyFile, $typeFile) {
    if (!is_file($bodyFile)) { return false; }
    $body = @file_get_contents($bodyFile);
    if ($body === false) { return false; }
    $type = is_file($typeFile) ? @file_get_contents($typeFile) : '';
    px_emit($body, $type === false ? '' : $type, 200);
    return true;
}

/**
 * MIDPlay only reads a handful of fields from Wattpad's v5 comment rows. Sending just those
 * keeps the payload around 2 KB instead of 13 KB, which matters on MIDP devices that choke
 * on larger HTTP bodies. json_encode() escapes non-ASCII as \uXXXX, avoiding flaky UTF-8
 * decoders on old phones.
 */
function px_compact_wattpad_comments($body) {
    $data = json_decode($body, true);
    if (!is_array($data) || !isset($data['comments']) || !is_array($data['comments'])) {
        return $body;
    }
    $out = array('pagination' => array(), 'comments' => array());
    if (isset($data['pagination']['after']['resourceId'])) {
        $out['pagination']['after'] = array(
            'namespace' => 'comments',
            'resourceId' => (string)$data['pagination']['after']['resourceId'],
        );
    }
    foreach ($data['comments'] as $comment) {
        if (!is_array($comment)) { continue; }
        $likes = 0;
        if (isset($comment['sentiments'][':like:']['count'])) {
            $likes = (int)$comment['sentiments'][':like:']['count'];
        }
        $out['comments'][] = array(
            'user' => array('name' => (string)($comment['user']['name'] ?? '')),
            'commentId' => array('resourceId' => (string)($comment['commentId']['resourceId'] ?? '')),
            'text' => (string)($comment['text'] ?? ''),
            'created' => (string)($comment['created'] ?? ''),
            'replyCount' => (int)($comment['replyCount'] ?? 0),
            'sentiments' => array(':like:' => array('count' => $likes)),
        );
    }
    $encoded = json_encode($out, JSON_INVALID_UTF8_SUBSTITUTE);
    return $encoded === false ? $body : $encoded;
}

function px_sweep_cache($dir, $maxAge) {
    if (!is_dir($dir)) { return; }
    // Cheap periodic cleanup so short-TTL entries do not accumulate forever.
    if (mt_rand(1, 32) !== 1) { return; }
    $now = time();
    $handle = @opendir($dir);
    if (!$handle) { return; }
    while (($name = readdir($handle)) !== false) {
        $file = $dir . '/' . $name;
        if ($name === '.' || $name === '..' || !is_file($file)) { continue; }
        if (($now - filemtime($file)) > $maxAge) { @unlink($file); }
    }
    closedir($handle);
}

if (is_file($bodyFile) && (time() - filemtime($bodyFile)) < $CACHE_TTL) {
    px_serve_cache($bodyFile, $typeFile);
}
px_sweep_cache($cacheDir, 900);

$userAgent = isset($_SERVER['HTTP_USER_AGENT']) ? trim((string)$_SERVER['HTTP_USER_AGENT']) : '';
if ($userAgent === '') {
    $userAgent = 'Mozilla/5.0';
}
// Wattpad's v5 web endpoints are friendlier to a browser UA than to a MIDP UA.
if (preg_match('#^https?://(?:www\.)?wattpad\.com/#i', $url)) {
    $userAgent = 'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36'
        . ' (KHTML, like Gecko) Chrome/120.0 Safari/537.36';
}

$ch = curl_init();
curl_setopt($ch, CURLOPT_URL, $url);
curl_setopt($ch, CURLOPT_RETURNTRANSFER, true);
curl_setopt($ch, CURLOPT_FOLLOWLOCATION, true);
curl_setopt($ch, CURLOPT_TIMEOUT, 20);
curl_setopt($ch, CURLOPT_CONNECTTIMEOUT, 10);
curl_setopt($ch, CURLOPT_USERAGENT, $userAgent);
curl_setopt($ch, CURLOPT_HTTPHEADER, array(
    'Accept: application/json, text/plain, */*',
    'Accept-Language: en-US,en;q=0.9',
));

$body = false;
$code = 0;
$contentType = '';
$error = '';
for ($attempt = 0; $attempt < 3; $attempt++) {
    $body = curl_exec($ch);
    $code = (int)curl_getinfo($ch, CURLINFO_HTTP_CODE);
    $contentType = (string)curl_getinfo($ch, CURLINFO_CONTENT_TYPE);
    $error = curl_error($ch);
    if ($error === '' && $code < 500 && $code !== 429) { break; }
    if ($attempt < 2) { usleep(300000); }
}
curl_close($ch);

if ($body === false || $error !== '') {
    // Last known good payload is better than an error on a flaky upstream.
    if (px_serve_cache($bodyFile, $typeFile)) { exit; }
    px_fail('Upstream error: ' . $error, 502);
}

if ($code >= 200 && $code < 300) {
    if (preg_match('#^https?://(?:www\.)?wattpad\.com/v5/comments/#i', $url)) {
        $body = px_compact_wattpad_comments($body);
        // This payload is compacted into compact JSON for the J2ME client.
        $contentType = 'application/json; charset=utf-8';
    }
    // External links must keep their original content type so the device browser
    // renders HTML instead of offering a JSON download.
    if (!is_dir($cacheDir)) { @mkdir($cacheDir, 0777, true); }
    @file_put_contents($bodyFile, $body);
    @file_put_contents($typeFile, $contentType);
}

px_emit($body, $contentType, $code);
