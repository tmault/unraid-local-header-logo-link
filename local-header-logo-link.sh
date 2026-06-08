#!/bin/bash
# name=Local Header Logo Link
# description=Point the Unraid header logo to this server's local webGUI URL.

set -u

IDENT_CFG="/boot/config/ident.cfg"
COMPONENT_DIR="/usr/local/emhttp/plugins/dynamix.my.servers/unraid-components/standalone"
LAYOUT_FILES=(
  "/usr/local/emhttp/plugins/dynamix/include/DefaultPageLayout/BodyInlineJS.php"
  "/usr/local/emhttp/webGui/include/DefaultPageLayout/BodyInlineJS.php"
)

read_ident_value() {
  local key="$1"
  if [ -r "$IDENT_CFG" ]; then
    sed -n "s/^${key}=\"\\(.*\\)\"/\\1/p" "$IDENT_CFG" | tr -d '\r' | head -n 1
  fi
}

server_name="$(read_ident_value NAME)"
server_name="${server_name:-$(hostname -s)}"
local_tld="$(read_ident_value LOCAL_TLD)"
local_tld="${local_tld:-local}"
use_ssl="$(read_ident_value USE_SSL)"
port_http="$(read_ident_value PORT)"
port_https="$(read_ident_value PORTSSL)"

server_name="$(printf '%s' "$server_name" | tr '[:upper:]' '[:lower:]')"
local_tld="$(printf '%s' "$local_tld" | tr '[:upper:]' '[:lower:]')"

if [ "$use_ssl" = "yes" ]; then
  scheme="https"
  port="${port_https:-443}"
  standard_port="443"
else
  scheme="http"
  port="${port_http:-80}"
  standard_port="80"
fi

local_url="${scheme}://${server_name}.${local_tld}"
if [ -n "$port" ] && [ "$port" != "$standard_port" ]; then
  local_url="${local_url}:${port}"
fi
local_url="${local_url}/Dashboard"

if [ ! -d "$COMPONENT_DIR" ]; then
  echo "Component directory not found: $COMPONENT_DIR"
  exit 1
fi

matched=0
patched=0

for component in "$COMPONENT_DIR"/HeaderOsVersion.standalone-*.js; do
  [ -f "$component" ] || continue

  if ! grep -q 'const unraidLogoHeaderLink = computed' "$component"; then
    continue
  fi

  matched=$((matched + 1))
  before="$(sed -n '/const unraidLogoHeaderLink = computed/,/title:/p' "$component" | sed -n 's/.*href: "\([^"]*\)".*/\1/p' | head -n 1)"

  sed -i "/const unraidLogoHeaderLink = computed/,/title:/ s|href: \"[^\"]*\"|href: \"$local_url\"|" "$component"
  sed -i '/createBaseVNode("a", {/,/aria-label/ s|target: "_blank"|target: "_self"|' "$component"

  after="$(sed -n '/const unraidLogoHeaderLink = computed/,/title:/p' "$component" | sed -n 's/.*href: "\([^"]*\)".*/\1/p' | head -n 1)"
  if [ "$after" = "$local_url" ]; then
    if [ "$before" != "$after" ]; then
      patched=$((patched + 1))
      echo "Patched $component: $before -> $after"
    else
      echo "Already patched $component: $after"
    fi
  else
    echo "Failed to patch $component: expected $local_url, found ${after:-<none>}"
    exit 1
  fi
done

if [ "$matched" -eq 0 ]; then
  echo "No HeaderOsVersion standalone component found in $COMPONENT_DIR"
  exit 1
fi

echo "Unraid header logo local URL: $local_url"
echo "Header components checked: $matched; changed: $patched"

layout_patched=0
for layout_file in "${LAYOUT_FILES[@]}"; do
  [ -f "$layout_file" ] || continue

  LOCAL_HEADER_LOGO_URL="$local_url" LAYOUT_FILE="$layout_file" php <<'PHP'
<?php
$file = getenv('LAYOUT_FILE');
$url = getenv('LOCAL_HEADER_LOGO_URL');
$content = file_get_contents($file);
if ($content === false) {
    fwrite(STDERR, "Unable to read $file\n");
    exit(1);
}

$start = '// local-header-logo-link begin';
$end = '// local-header-logo-link end';
$encodedUrl = json_encode($url);
$block = <<<JS
$start
(function() {
  var localHeaderLogoUrl = $encodedUrl;

  function applyLocalHeaderLogoLink() {
    var selector = 'a[href="https://unraid.net"], a[href="https://unraid.net/"], a[href="http://unraid.net"], a[href="http://unraid.net/"]';
    document.querySelectorAll(selector).forEach(function(anchor) {
      var logo = anchor.querySelector('img[src="/webGui/images/UN-logotype-gradient.svg"], img[src$="/webGui/images/UN-logotype-gradient.svg"]');
      if (logo) {
        anchor.setAttribute('href', localHeaderLogoUrl);
        anchor.removeAttribute('target');
        anchor.classList.add('localURL');
      }
    });
  }

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', applyLocalHeaderLogoLink);
  } else {
    applyLocalHeaderLogoLink();
  }

  if (window.MutationObserver) {
    new MutationObserver(applyLocalHeaderLogoLink).observe(document.documentElement, {childList: true, subtree: true});
  }

  window.setTimeout(applyLocalHeaderLogoLink, 500);
  window.setTimeout(applyLocalHeaderLogoLink, 2000);
})();
$end
JS;

$pattern = '/' . preg_quote($start, '/') . '.*?' . preg_quote($end, '/') . "\\n*/s";
$content = preg_replace($pattern, '', $content);
$anchor = "\$('body').on('click','a,.ca_href', function(e) {";
if (strpos($content, $anchor) !== false) {
    $content = str_replace($anchor, $block . "\n\n" . $anchor, $content);
} else {
    $content .= "\n\n" . $block . "\n";
}

if (file_put_contents($file, $content) === false) {
    fwrite(STDERR, "Unable to write $file\n");
    exit(1);
}

echo "Patched logo DOM override in $file\n";
PHP
  layout_patched=$((layout_patched + 1))
done

if [ "$layout_patched" -eq 0 ]; then
  echo "No DefaultPageLayout BodyInlineJS.php files found for DOM override"
  exit 1
fi

echo "Layout files patched: $layout_patched"
