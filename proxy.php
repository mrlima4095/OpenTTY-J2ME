<?php
/**
 * Small read-only HTTP relay for J2ME clients.
 *
 * Besides forwarding the request it buffers a short-lived disk cache, retries
 * transient upstream failures and always sends Content-Length. The last point
 * matters on old MIDP stacks: a chunked response can be read only partially,
 * which makes JSON endpoints (notably Wattpad's v5 comments) look corrupted.
 *
 * HTML/CSS pages are rewritten so relative links and redirects ("/foo", "../foo",
 * "//host/foo") keep pointing at the proxied site instead of resolving against
 * this proxy's host. Form submissions (GET and POST) are forwarded to that site
 * as well. JSON, images and other binary payloads are left untouched.
 */

/**
 * Query strings may arrive as ?url=<encoded> or as ?<absolute URL>.
 * GET forms append their own fields after our url= parameter; those fields must
 * be forwarded to the real site instead of being swallowed as part of its URL.
 * Pages with action="" replace the whole query, and some browsers send only the
 * origin as Referer, so rewritten forms also carry a __px_url hidden field.
 */
function px_target_from_query($query) {
    if ($query === null || $query === false || $query === '') { return ''; }
    if (preg_match('/(?:^|&)url=([^&]*)/', $query, $match)) {
        return rawurldecode($match[1]);
    }
    if (preg_match('/(?:^|&)__px_url=([^&]*)/', $query, $match)) {
        return rawurldecode($match[1]);
    }
    if (preg_match('#^https?://#i', $query)) { return $query; }
    return '';
}

function px_extra_query_pairs($query, $skipTarget) {
    $pairs = array();
    foreach (explode('&', (string)$query) as $pair) {
        if ($pair === '' || ($skipTarget && preg_match('#^(?:url|__px_url)=#', $pair))) { continue; }
        $pairs[] = $pair;
    }
    return $pairs;
}

$queryString = isset($_SERVER['QUERY_STRING']) ? $_SERVER['QUERY_STRING'] : '';
$method = isset($_SERVER['REQUEST_METHOD']) ? strtoupper((string)$_SERVER['REQUEST_METHOD']) : 'GET';
if ($method === '') { $method = 'GET'; }
$clientContentType = isset($_SERVER['CONTENT_TYPE']) ? (string)$_SERVER['CONTENT_TYPE'] : '';
$requestBody = '';
if ($method !== 'GET' && $method !== 'HEAD') {
    $rawBody = @file_get_contents('php://input');
    $requestBody = $rawBody === false ? '' : $rawBody;
}

$url = px_target_from_query($queryString);
$extraQuery = array();
if (preg_match('/(?:^|&)(?:url|__px_url)=/', $queryString)) {
    $extraQuery = px_extra_query_pairs($queryString, true);
} elseif ($url !== '' && preg_match('#^https?://#i', $queryString)) {
    // Legacy raw ?https://host/path form has no separate fields.
    $extraQuery = array();
} else {
    // POST submissions keep the hidden target in the body, not the query.
    if ($url === '' && $requestBody !== '') {
        if (stripos($clientContentType, 'application/x-www-form-urlencoded') !== false) {
            parse_str($requestBody, $postFields);
            if (isset($postFields['__px_url'])) {
                $url = (string)$postFields['__px_url'];
                $extraQuery = px_extra_query_pairs($queryString, true);
                // The hidden field is proxy bookkeeping, not a site form field.
                $stripped = preg_replace('/(?:^|&)__px_url=[^&]*/', '', $requestBody);
                $requestBody = trim((string)$stripped, '&');
            }
        } elseif (preg_match('~name=["\']__px_url["\'][\s\S]{0,500}?\r?\n\r?\n([^\r\n]*)~i', $requestBody, $match)) {
            $url = trim($match[1]);
            $extraQuery = px_extra_query_pairs($queryString, true);
        }
    }
    // Last resort: the referer of the previous proxied page.
    if ($url === '') {
        $referer = isset($_SERVER['HTTP_REFERER']) ? $_SERVER['HTTP_REFERER'] : '';
        $refParts = $referer === '' ? false : parse_url($referer);
        $selfHost = isset($_SERVER['HTTP_HOST']) ? strtolower((string)$_SERVER['HTTP_HOST']) : '';
        $sameHost = is_array($refParts)
            && (!isset($refParts['host']) || strtolower((string)$refParts['host']) === $selfHost);
        if ($sameHost && isset($refParts['query'])) {
            $refTarget = px_target_from_query($refParts['query']);
            if ($refTarget !== '') {
                $url = $refTarget;
                $extraQuery = px_extra_query_pairs($queryString, true);
            }
        }
        // Pages cached before the hidden field was added still submit Google's
        // parameters with only the origin as Referer. Recognise that shape.
        if ($url === ''
            && preg_match('/(?:^|&)(?:q|btnG|btnI)=/', $queryString)
            && preg_match('/(?:^|&)(?:sca_esv|sxsrf|ei|iflsig|source)=/', $queryString)) {
            $url = 'https://www.google.com/search';
            $extraQuery = px_extra_query_pairs($queryString, true);
        }
    }
}
if ($url === '' || $url === false) {
    px_fail('No URL provided', 400);
}
if (!preg_match('#^https?://#i', $url)) {
    // Only bare host names are safe to prefix; never turn "q=foo" into a host.
    if (preg_match('#^[A-Za-z0-9.-]+(?::\d+)?(?:/|$)#', $url)) {
        $url = 'https://' . $url;
    } else {
        px_fail('No URL provided', 400);
    }
}
// Old proxied Google homepages used action="" and submit q= to the bare host.
if (count($extraQuery) > 0
    && preg_match('#^https?://(?:www\.)?google\.[a-z.]+/?$#i', $url)
    && preg_match('/(?:^|&)q=/', implode('&', $extraQuery))) {
    // rtrim avoids a second empty match at end-of-string from "/?$".
    $url = rtrim($url, '/') . '/search';
}
if (count($extraQuery) > 0) {
    $url .= (strpos($url, '?') === false ? '?' : '&') . implode('&', $extraQuery);
}

/** Absolute URL of this script, used as the destination of every rewritten link. */
function px_proxy_base() {
    $https = (!empty($_SERVER['HTTPS']) && strtolower((string)$_SERVER['HTTPS']) !== 'off')
        || (isset($_SERVER['HTTP_X_FORWARDED_PROTO'])
            && strtolower((string)$_SERVER['HTTP_X_FORWARDED_PROTO']) === 'https');
    $host = isset($_SERVER['HTTP_HOST']) ? $_SERVER['HTTP_HOST'] : 'opentty.fun';
    $path = isset($_SERVER['SCRIPT_NAME']) ? $_SERVER['SCRIPT_NAME'] : '/proxy.php';
    return ($https ? 'https' : 'http') . '://' . $host . $path . '?url=';
}

$proxyBase = px_proxy_base();
$cacheDir = sys_get_temp_dir() . '/midplayproxycache';
// Rewritten HTML embeds the proxy host, so it must not be shared between hosts.
$cacheKey = md5($proxyBase . '|' . $url);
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

/** Sends an upstream redirect back through this proxy instead of the real host. */
function px_redirect($location, $code) {
    header('Location: ' . $location, true, $code);
    header('Content-Type: text/plain; charset=utf-8');
    header('Content-Length: 0');
    header('Connection: close');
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

/**
 * Resolves a relative reference against the final URL of the proxied page.
 * Fragments, empty values and non-http schemes are left alone.
 */
function px_resolve_url($base, $ref) {
    $ref = trim((string)$ref);
    $ref = str_replace('\\/', '/', $ref);
    if ($ref === '' || $ref[0] === '#') { return null; }
    if (preg_match('#^[a-z][a-z0-9+.-]*:#i', $ref)) {
        return preg_match('#^https?://#i', $ref) ? $ref : null;
    }
    $parts = parse_url($base);
    if (!is_array($parts)) { return null; }
    $scheme = isset($parts['scheme']) ? $parts['scheme'] : 'https';
    $host = isset($parts['host']) ? $parts['host'] : '';
    $port = isset($parts['port']) ? ':' . $parts['port'] : '';
    $origin = $scheme . '://' . $host . $port;
    if (strpos($ref, '//') === 0) { return $scheme . ':' . $ref; }
    if ($ref[0] === '/') { return $origin . $ref; }
    $path = isset($parts['path']) ? $parts['path'] : '/';
    if ($ref[0] === '?') { return $origin . $path . $ref; }
    $dir = substr($path, 0, strrpos($path, '/') + 1);
    $segments = array();
    foreach (explode('/', $dir . $ref) as $segment) {
        if ($segment === '' || $segment === '.') { continue; }
        if ($segment === '..') { array_pop($segments); continue; }
        $segments[] = $segment;
    }
    return $origin . '/' . implode('/', $segments);
}

/** JS string literals often escape "/" as "\\/"; normalise before resolving. */
function px_js_unescape($value) {
    return str_replace(array('\\/', '\\\\'), array('/', '\\'), (string)$value);
}

/** Only rewrite JS strings that look like URLs; minified code is full of other quotes. */
function px_is_url_ref($ref) {
    $ref = px_js_unescape($ref);
    if ($ref === '' || $ref[0] === '#') { return false; }
    if (preg_match('#^(?:https?://|//|/|\.\.?/|\?)#i', $ref)) { return true; }
    // Bare relative names such as "proximo.html" are valid, but minified JS
    // strings containing commas, "=" or parentheses are not URLs.
    return (bool)preg_match('#^[A-Za-z0-9_.~%+-]+(?:/|\?|$)#', $ref)
        && !preg_match('#[,;(){}=]#', $ref);
}

function px_proxify($target, $proxyBase) {
    if ($proxyBase === '') { return $target; }
    if (strpos($target, $proxyBase) === 0) { return $target; }
    // Same proxy under a different http/https scheme must not be wrapped twice.
    $targetParts = parse_url($target);
    $baseParts = parse_url($proxyBase);
    if (is_array($targetParts) && is_array($baseParts)
        && isset($targetParts['host'], $baseParts['host'], $targetParts['path'], $baseParts['path'])
        && strtolower($targetParts['host']) === strtolower($baseParts['host'])
        && $targetParts['path'] === $baseParts['path']
        && isset($targetParts['query']) && strpos($targetParts['query'], 'url=') === 0) {
        return $target;
    }
    return $proxyBase . rawurlencode($target);
}

/** Rewrites links, CSS urls and JS redirects so "/" means the proxied site's root. */
function px_rewrite_document($body, $base, $proxyBase) {
    $selfAction = px_proxify($base, $proxyBase);
    // action="" submits to the current document URL and drops our ?url= target.
    // A hidden field keeps the target even when the browser strips the Referer.
    $body = preg_replace_callback(
        '#<form\b([^>]*)>#i',
        function ($m) use ($selfAction, $base) {
            $attrs = $m[1];
            if (preg_match('~\baction\s*=\s*(["\'])(?:|#)\1~i', $attrs)) {
                $attrs = preg_replace_callback(
                    '~(\baction\s*=\s*)(["\'])(?:|#)\2~i',
                    function ($a) use ($selfAction) {
                        return $a[1] . $a[2] . $selfAction . $a[2];
                    },
                    $attrs
                );
            } elseif (!preg_match('#\baction\s*=#i', $attrs)) {
                $attrs = ' action="' . $selfAction . '"' . $attrs;
            }
            $hidden = '';
            if (stripos($attrs, '__px_url') === false) {
                $hidden = '<input type="hidden" name="__px_url" value="'
                    . htmlspecialchars($base, ENT_QUOTES, 'UTF-8') . '">';
            }
            return '<form' . $attrs . '>' . $hidden;
        },
        $body
    );
    $body = preg_replace_callback(
        '#\b(srcset|data-srcset)\s*=\s*(["\'])(.*?)\2#is',
        function ($m) use ($base, $proxyBase) {
            $candidates = explode(',', $m[3]);
            foreach ($candidates as $i => $candidate) {
                if (!preg_match('#^(\s*)([^\s,]+)(\s*.*)$#s', $candidate, $part)) { continue; }
                $ref = px_js_unescape(html_entity_decode($part[2], ENT_QUOTES, 'UTF-8'));
                if (!px_is_url_ref($ref)) { continue; }
                $target = px_resolve_url($base, $ref);
                if ($target === null) { continue; }
                $candidates[$i] = $part[1] . px_proxify($target, $proxyBase) . $part[3];
            }
            return $m[1] . '=' . $m[2] . implode(',', $candidates) . $m[2];
        },
        $body
    );
    $attrs = 'href|src|action|formaction|poster|background|data-src|data-href|data-url';
    $body = preg_replace_callback(
        '#\b(' . $attrs . ')\s*=\s*("|\')([^"\']*)\2#i',
        function ($m) use ($base, $proxyBase) {
            $ref = px_js_unescape(html_entity_decode($m[3], ENT_QUOTES, 'UTF-8'));
            if (!px_is_url_ref($ref)) { return $m[0]; }
            $target = px_resolve_url($base, $ref);
            if ($target === null) { return $m[0]; }
            return $m[1] . '=' . $m[2] . px_proxify($target, $proxyBase) . $m[2];
        },
        $body
    );
    $body = preg_replace_callback(
        '#\b(' . $attrs . ')\s*=\s*([^\s"\'<>]+)#i',
        function ($m) use ($base, $proxyBase) {
            $ref = px_js_unescape(html_entity_decode($m[2], ENT_QUOTES, 'UTF-8'));
            if (!px_is_url_ref($ref)) { return $m[0]; }
            $target = px_resolve_url($base, $ref);
            if ($target === null) { return $m[0]; }
            return $m[1] . '=' . px_proxify($target, $proxyBase);
        },
        $body
    );
    $body = preg_replace_callback(
        '#\burl\s*\(\s*(["\']?)([^)\'"]+)\1\s*\)#i',
        function ($m) use ($base, $proxyBase) {
            $ref = trim($m[2]);
            if (!px_is_url_ref($ref)) { return $m[0]; }
            $target = px_resolve_url($base, $ref);
            if ($target === null) { return $m[0]; }
            return 'url(' . $m[1] . px_proxify($target, $proxyBase) . $m[1] . ')';
        },
        $body
    );
    $body = preg_replace_callback(
        '#(<meta[^>]+content\s*=\s*["\'])([^"\']*)(["\'])#i',
        function ($m) use ($base, $proxyBase) {
            if (!preg_match('#\burl\s*=\s*([^;\s]+)#i', $m[2], $found)) { return $m[0]; }
            $raw = trim($found[1], " \t\n\r\0\x0B\"'");
            $target = px_resolve_url($base, $raw);
            if ($target === null) { return $m[0]; }
            $value = str_replace($found[1], px_proxify($target, $proxyBase), $m[2]);
            return $m[1] . $value . $m[3];
        },
        $body
    );
    $body = preg_replace_callback(
        '#(\b(?:window\s*\.\s*location|document\s*\.\s*location|(?:self|top|parent)\s*\.\s*location|location)(?:\s*\.\s*href)?\s*(?:=|\.\s*(?:assign|replace)\s*\()\s*)(["\'])([^"\']+)\2#i',
        function ($m) use ($base, $proxyBase) {
            $ref = px_js_unescape($m[3]);
            if (!px_is_url_ref($ref)) { return $m[0]; }
            $target = px_resolve_url($base, $ref);
            if ($target === null) { return $m[0]; }
            return $m[1] . $m[2] . px_proxify($target, $proxyBase) . $m[2];
        },
        $body
    );
    // Scripts often fetch relative API paths; send those through the proxy too.
    $body = preg_replace_callback(
        '#(\bfetch\s*\(\s*)(["\'])([^"\']+)\2#i',
        function ($m) use ($base, $proxyBase) {
            $ref = px_js_unescape($m[3]);
            if (!px_is_url_ref($ref)) { return $m[0]; }
            $target = px_resolve_url($base, $ref);
            if ($target === null) { return $m[0]; }
            return $m[1] . $m[2] . px_proxify($target, $proxyBase) . $m[2];
        },
        $body
    );
    $body = preg_replace_callback(
        '#(\.\s*open\s*\(\s*(?:["\'][^"\']*["\']\s*,\s*)?)(["\'])([^"\']+)\2#i',
        function ($m) use ($base, $proxyBase) {
            $ref = px_js_unescape($m[3]);
            if (!px_is_url_ref($ref)) { return $m[0]; }
            $target = px_resolve_url($base, $ref);
            if ($target === null) { return $m[0]; }
            return $m[1] . $m[2] . px_proxify($target, $proxyBase) . $m[2];
        },
        $body
    );
    $body = preg_replace_callback(
        '#(\burl\s*:\s*)(["\'])([^"\']+)\2#i',
        function ($m) use ($base, $proxyBase) {
            $ref = px_js_unescape($m[3]);
            if (!px_is_url_ref($ref)) { return $m[0]; }
            $target = px_resolve_url($base, $ref);
            if ($target === null) { return $m[0]; }
            return $m[1] . $m[2] . px_proxify($target, $proxyBase) . $m[2];
        },
        $body
    );
    return $body;
}

if ($method === 'GET' && is_file($bodyFile)
    && (time() - filemtime($bodyFile)) < $CACHE_TTL) {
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

// Reddit's image CDN treats an HTML-first Accept as a browser navigation: it
// 307-redirects to www.reddit.com/media, which then blocks bots with 403 HTML.
// Ask only for formats old MIDP devices can decode (no WebP) so i.redd.it,
// preview.redd.it and external-preview.redd.it return the raw image.
$accept = 'text/html,application/xhtml+xml,application/xml;q=0.9,application/json;q=0.8,*/*;q=0.7';
if (preg_match('#^https?://(?:[a-z0-9-]+\.)?redd\.it/#i', $url)
    || preg_match('#^https?://(?:www\.|old\.)?reddit\.com/media#i', $url)
    || preg_match('#\.(?:jpe?g|png|gif|webp)(?:\?|$)#i', $url)) {
    $accept = 'image/jpeg,image/png,image/gif;q=0.9,*/*;q=0.5';
} elseif (preg_match('#^https?://(?:www\.)?wattpad\.com/v5/#i', $url)) {
    $accept = 'application/json, text/plain, */*';
}

$forwardHeaders = array(
    'Accept: ' . $accept,
    'Accept-Language: en-US,en;q=0.9',
);
if ($method !== 'GET' && $method !== 'HEAD' && $clientContentType !== '') {
    $forwardHeaders[] = 'Content-Type: ' . $clientContentType;
}

$redirectLocation = '';
$ch = curl_init();
curl_setopt($ch, CURLOPT_URL, $url);
curl_setopt($ch, CURLOPT_RETURNTRANSFER, true);
curl_setopt($ch, CURLOPT_FOLLOWLOCATION, true);
curl_setopt($ch, CURLOPT_MAXREDIRS, 10);
curl_setopt($ch, CURLOPT_TIMEOUT, 20);
curl_setopt($ch, CURLOPT_CONNECTTIMEOUT, 10);
curl_setopt($ch, CURLOPT_USERAGENT, $userAgent);
curl_setopt($ch, CURLOPT_HTTPHEADER, $forwardHeaders);
if ($method === 'POST') {
    curl_setopt($ch, CURLOPT_POST, true);
    curl_setopt($ch, CURLOPT_POSTFIELDS, $requestBody);
} elseif ($method === 'HEAD') {
    curl_setopt($ch, CURLOPT_NOBODY, true);
} elseif ($method !== 'GET') {
    curl_setopt($ch, CURLOPT_CUSTOMREQUEST, $method);
    if ($requestBody !== '') { curl_setopt($ch, CURLOPT_POSTFIELDS, $requestBody); }
}
curl_setopt($ch, CURLOPT_HEADERFUNCTION, function ($ch, $headerLine) use (&$redirectLocation) {
    $length = strlen($headerLine);
    if (preg_match('#^Location:\s*([^\r\n]+)#i', $headerLine, $match)) {
        $redirectLocation = trim($match[1]);
    }
    return $length;
});

$body = false;
$code = 0;
$contentType = '';
$error = '';
$finalUrl = $url;
for ($attempt = 0; $attempt < 3; $attempt++) {
    $body = curl_exec($ch);
    $code = (int)curl_getinfo($ch, CURLINFO_HTTP_CODE);
    $contentType = (string)curl_getinfo($ch, CURLINFO_CONTENT_TYPE);
    $effective = (string)curl_getinfo($ch, CURLINFO_EFFECTIVE_URL);
    if ($effective !== '') { $finalUrl = $effective; }
    $error = curl_error($ch);
    if ($error === '' && $code < 500 && $code !== 429) { break; }
    if ($attempt < 2) { usleep(300000); }
}
curl_close($ch);

if ($body === false || $error !== '') {
    // Last known good payload is better than an error on a flaky upstream,
    // but never replay a cached GET result for a form submission.
    if ($method === 'GET' && px_serve_cache($bodyFile, $typeFile)) { exit; }
    px_fail('Upstream error: ' . $error, 502);
}

if ($code >= 300 && $code < 400 && $redirectLocation !== '') {
    // curl normally follows redirects; this covers capped/failed chains too.
    $base = $finalUrl === '' ? $url : $finalUrl;
    $target = px_resolve_url($base, px_js_unescape($redirectLocation));
    if ($target !== null) { px_redirect(px_proxify($target, $proxyBase), $code); }
}

if ($contentType === '' && is_string($body)
    && preg_match('#^\s*(?:<!doctype\s+html|<html)#i', $body)) {
    $contentType = 'text/html; charset=utf-8';
}

if ($code >= 200 && $code < 300 && ($method === 'GET' || $method === 'HEAD')) {
    if (preg_match('#^https?://(?:www\.)?wattpad\.com/v5/comments/#i', $url)) {
        $body = px_compact_wattpad_comments($body);
        // This payload is compacted into compact JSON for the J2ME client.
        $contentType = 'application/json; charset=utf-8';
    } elseif (preg_match('#^(?:text/html|application/xhtml\+xml|text/css)#i', $contentType)) {
        // Resolve every relative URL against the page that actually responded,
        // otherwise "/" would point to this proxy's host instead of the site.
        $body = px_rewrite_document($body, $finalUrl, $proxyBase);
    }
    // External links must keep their original content type so the device browser
    // renders HTML instead of offering a JSON download.
    if (!is_dir($cacheDir)) { @mkdir($cacheDir, 0777, true); }
    @file_put_contents($bodyFile, $body);
    @file_put_contents($typeFile, $contentType);
}

px_emit($body, $contentType, $code);
