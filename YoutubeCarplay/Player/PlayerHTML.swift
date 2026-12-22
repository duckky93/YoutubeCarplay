import Foundation

/// HTML/JS for the official YouTube IFrame Player API, hosted inside a WKWebView.
/// Docs: https://developers.google.com/youtube/iframe_api_reference
enum PlayerHTML {
    /// Origin the page pretends to be loaded from. YouTube needs a non-empty origin/referrer
    /// for embeds (otherwise "Error 153 – video player configuration error").
    static let origin = "https://youtubecarplay.local"

    static var page: String {
        """
        <!DOCTYPE html>
        <html>
        <head>
          <meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no">
          <style>
            html, body { margin: 0; height: 100%; background: #000; overflow: hidden; }
            #player { position: absolute; inset: 0; width: 100%; height: 100%; }
          </style>
        </head>
        <body>
          <div id="player"></div>
          <script>
            var player = null;
            var pendingId = null;

            function post(event, data) {
              window.webkit.messageHandlers.player.postMessage({ event: event, data: data === undefined ? null : data });
            }

            function reportMeta() {
              if (!player || !player.getVideoData) return;
              var d = player.getVideoData();
              if (d && d.video_id) post('meta', { id: d.video_id, title: d.title || '', author: d.author || '' });
            }

            function onYouTubeIframeAPIReady() {
              player = new YT.Player('player', {
                width: '100%', height: '100%',
                playerVars: { playsinline: 1, autoplay: 1, rel: 0, fs: 1, origin: '\(origin)' },
                events: {
                  onReady: function () {
                    post('ready');
                    if (pendingId) { player.loadVideoById(pendingId); pendingId = null; }
                  },
                  onStateChange: function (e) { post('state', e.data); reportMeta(); },
                  onError: function (e) { post('error', e.data); }
                }
              });
            }

            // Called from Swift.
            function ytLoad(id) {
              if (player && player.loadVideoById) { player.loadVideoById(id); } else { pendingId = id; }
            }
            function ytPlay()  { player && player.playVideo && player.playVideo(); }
            function ytPause() { player && player.pauseVideo && player.pauseVideo(); }
            function ytSeek(seconds) { player && player.seekTo && player.seekTo(seconds, true); }

            setInterval(function () {
              if (player && player.getCurrentTime) {
                post('time', { current: player.getCurrentTime() || 0, duration: player.getDuration() || 0 });
              }
            }, 1000);
          </script>
          <script src="https://www.youtube.com/iframe_api"></script>
        </body>
        </html>
        """
    }

    /// Injected into every frame, including the cross-origin youtube.com iframe that owns the
    /// real <video> element. It allows AirPlay on that element and reports whether the video is
    /// currently playing on a wireless (AirPlay) target such as the car's display.
    static let airPlayBridgeScript = """
    (function () {
      if (window.__ytcpAirPlayBridge) return;
      window.__ytcpAirPlayBridge = true;

      function hook(video) {
        if (video.__ytcpHooked) return;
        video.__ytcpHooked = true;
        video.setAttribute('x-webkit-airplay', 'allow');
        video.disableRemotePlayback = false;
        function report() {
          try {
            window.webkit.messageHandlers.player.postMessage({
              event: 'airplay',
              data: !!video.webkitCurrentPlaybackTargetIsWireless
            });
          } catch (e) {}
        }
        video.addEventListener('webkitcurrentplaybacktargetiswirelesschanged', report);
        report();
      }

      function scan() { document.querySelectorAll('video').forEach(hook); }
      new MutationObserver(scan).observe(document, { childList: true, subtree: true });
      scan();
    })();
    """
}
