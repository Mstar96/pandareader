enum WeReadTurnMode {
  paged, // 双栏/翻页模式：派发键盘左右键
  scroll, // 单栏滚屏模式：平滑上下滚一屏（保留约 14% 衔接行）
}

class WeReadScripts {
  static const String homeUrl = 'https://weread.qq.com/';

  /// 桌面端 User-Agent，防止移动端被拦截跳转官方 App
  static const String desktopUserAgent =
      'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) '
      'AppleWebKit/537.36 (KHTML, like Gecko) '
      'Chrome/131.0.0.0 Safari/537.36';

  /// 精准拓宽阅读区：仅调整 readerChapterContent 尺寸与外层背景，绝不干扰内部 canvas 图层
  static String buildAdaptiveCssJs({
    required bool enable,
    required double viewportWidth,
  }) {
    final flag = enable ? 'true' : 'false';
    final isCompact = viewportWidth < 600;
    final contentWidth = isCompact ? '100%' : 'calc(100% - 24px)';

    return '''
      (function() {
        const styleId = 'pandareader-adaptive-style';
        let style = document.getElementById(styleId);
        const enable = $flag;
        const isReader = location.pathname.indexOf('/web/reader/') !== -1;

        function notifyCanvasRelayout() {
          requestAnimationFrame(function() {
            window.dispatchEvent(new Event('resize'));
          });
          setTimeout(function() {
            window.dispatchEvent(new Event('resize'));
          }, 180);
        }

        if (!enable || !isReader) {
          if (style) style.remove();
          document.documentElement.style.removeProperty('--pr-paper-bg');
          notifyCanvasRelayout();
          return;
        }

        function tagPagerButtons() {
          const candidates = document.querySelectorAll(
            'button, .renderTarget_pager_button, .renderTarget_pager_button_right'
          );
          candidates.forEach(function(btn) {
            const text = (btn.innerText || btn.textContent || '').trim();
            if (text.indexOf('上一页') !== -1) {
              if (btn.getAttribute('data-pr-pager') !== 'prev') {
                btn.setAttribute('data-pr-pager', 'prev');
              }
            } else if (text.indexOf('下一页') !== -1) {
              if (btn.getAttribute('data-pr-pager') !== 'next') {
                btn.setAttribute('data-pr-pager', 'next');
              }
            }
          });
        }

        function syncPaperBackground() {
          const paper = document.querySelector('.readerChapterContent');
          if (!paper) return;
          const bg = getComputedStyle(paper).backgroundColor;
          if (bg && bg !== 'transparent' && bg !== 'rgba(0, 0, 0, 0)') {
            document.documentElement.style.setProperty('--pr-paper-bg', bg);
          }
        }

        const css = `
          .readerTopBar,
          .readerControls,
          [data-pr-pager="prev"],
          [data-pr-pager="next"],
          .renderTarget_pager_button,
          .renderTarget_pager_button_right {
            display: none !important;
          }

          html,
          body.wr_page_reader,
          .wr_horizontalReader,
          .wr_horizontalReader_app_content,
          .readerChapterContent_container {
            background-color: var(--pr-paper-bg, inherit) !important;
          }

          .readerChapterContent {
            width: $contentWidth !important;
            max-width: none !important;
            min-width: 0 !important;
            margin: 0 auto !important;
            border-radius: 0 !important;
            box-shadow: none !important;
            box-sizing: border-box !important;
          }

          .wr_horizontalReader .readerChapterContent {
            height: calc(100% - 26px) !important;
            min-height: 0 !important;
          }
        `;

        if (!style) {
          style = document.createElement('style');
          style.id = styleId;
          document.head.appendChild(style);
        }
        style.textContent = css;
        tagPagerButtons();
        syncPaperBackground();

        if (!window.__prDomObserver) {
          let scheduled = false;
          window.__prDomObserver = new MutationObserver(function() {
            if (!document.getElementById(styleId) || scheduled) return;
            scheduled = true;
            requestAnimationFrame(function() {
              scheduled = false;
              tagPagerButtons();
              syncPaperBackground();
            });
          });
          window.__prDomObserver.observe(document.body, {
            childList: true,
            subtree: true,
            attributes: true,
            attributeFilter: ['class']
          });
        }

        notifyCanvasRelayout();
      })();
    ''';
  }

  /// 注入分区域触屏监听：左 25% 上一页、右 25% 下一页、中间 50% 呼出/隐藏顶部栏
  static String buildEdgeTapJs() {
    return '''
      (function() {
        if (window.__prEdgeTapBound) return;
        window.__prEdgeTapBound = true;

        let startX = 0, startY = 0, startTime = 0;

        document.addEventListener('pointerdown', function(e) {
          if (e.pointerType === 'mouse' && e.button !== 0) return;
          startX = e.clientX;
          startY = e.clientY;
          startTime = Date.now();
        }, true);

        document.addEventListener('pointerup', function(e) {
          if (location.pathname.indexOf('/web/reader/') === -1) return;
          if (e.pointerType === 'mouse' && e.button !== 0) return;

          // 过滤手指滑动和长按，避免干扰上下滚屏与长按划线
          const dx = Math.abs(e.clientX - startX);
          const dy = Math.abs(e.clientY - startY);
          const dt = Date.now() - startTime;
          if (dx > 12 || dy > 12 || dt > 320) return;

          const sel = window.getSelection && window.getSelection().toString();
          if (sel && sel.trim().length > 0) return;

          const target = e.target;
          if (target && target.closest && target.closest(
            'a, button, input, textarea, .readerControls, .readerTopBar, .readerCatalog, .readerNotePanel, .reader_toolbar_container, .wr_mask, .wr_dialog'
          )) {
            return;
          }

          if (!window.flutter_inappwebview || !window.flutter_inappwebview.callHandler) {
            return;
          }

          const ratio = e.clientX / window.innerWidth;
          if (ratio <= 0.25) {
            window.flutter_inappwebview.callHandler('edgeTurnPage', 'prev');
          } else if (ratio >= 0.75) {
            window.flutter_inappwebview.callHandler('edgeTurnPage', 'next');
          } else {
            window.flutter_inappwebview.callHandler('centerTap');
          }
        }, true);
      })();
    ''';
  }

  /// 生成翻页执行的 JS（forward = true 下一页，false 上一页；自动兼容横向分页与纵向滚屏）
  static String buildTurnPageJs(WeReadTurnMode mode, {bool forward = true}) {
    final key = forward ? 'ArrowRight' : 'ArrowLeft';
    final keyCode = forward ? 39 : 37;
    final dispatchArrowJs =
        '''
      document.dispatchEvent(new KeyboardEvent('keydown', {
        key: '$key',
        code: '$key',
        keyCode: $keyCode,
        which: $keyCode,
        bubbles: true,
        cancelable: true
      }));
    ''';

    if (mode == WeReadTurnMode.paged) {
      return '(function() { $dispatchArrowJs })();';
    } else if (forward) {
      return '''
        (function() {
          const isHorizontal = Boolean(
            document.querySelector(
              '.wr_horizontalReader, .wr_horizontalReader_app_content, .reader_horizontal'
            )
          );
          const canScroll =
              (document.documentElement.scrollHeight - window.innerHeight) > 40;
          if (isHorizontal || !canScroll) {
            $dispatchArrowJs
            return;
          }
          const nearBottom =
              (window.innerHeight + window.scrollY) >=
              (document.documentElement.scrollHeight - 24);
          if (nearBottom) {
            const nextBtn =
                document.querySelector('.readerFooter_button') ||
                document.querySelector('[data-pr-pager="next"]') ||
                document.querySelector('.renderTarget_pager_button_right');
            if (nextBtn) {
              nextBtn.click();
              return;
            }
          }
          window.scrollBy({
            top: Math.round(window.innerHeight * 0.86),
            behavior: 'smooth'
          });
        })();
      ''';
    } else {
      return '''
        (function() {
          const isHorizontal = Boolean(
            document.querySelector(
              '.wr_horizontalReader, .wr_horizontalReader_app_content, .reader_horizontal'
            )
          );
          const canScroll =
              (document.documentElement.scrollHeight - window.innerHeight) > 40;
          if (isHorizontal || !canScroll) {
            $dispatchArrowJs
            return;
          }
          if (window.scrollY <= 12) {
            const prevBtn =
                document.querySelector('[data-pr-pager="prev"]') ||
                document.querySelector('.renderTarget_pager_button:not(.renderTarget_pager_button_right)');
            if (prevBtn) {
              prevBtn.click();
              return;
            }
          }
          window.scrollBy({
            top: -Math.round(window.innerHeight * 0.86),
            behavior: 'smooth'
          });
        })();
      ''';
    }
  }
}
