import { ref } from 'vue';

export const useLoadWithRetry = (config = {}) => {
  const maxRetry = config.maxRetry || 3;
  const backoff = config.backoff || 1000;
  const type = config.type || '';

  const isLoaded = ref(false);
  const hasError = ref(false);
  const loadedUrl = ref('');

  const loadWithRetry = async url => {
    // Bust HTTP caches on retry: a first-attempt 500/404 (e.g. ActiveStorage
    // FileNotFoundError before the blob finishes uploading) otherwise sticks
    // in the browser cache and every retry fails with the same response.
    const urlForAttempt = attempt => {
      if (attempt === 0) return url;
      const sep = url.includes('?') ? '&' : '?';
      return `${url}${sep}_retry=${attempt}&_=${Date.now()}`;
    };

    const attemptLoad = async attempt => {
      const requestUrl = urlForAttempt(attempt);
      return new Promise((resolve, reject) => {
        let media;
        if (type === 'image') {
          media = new Image();
          media.onload = () => resolve(requestUrl);
          media.onerror = () => reject(new Error('Failed to load image'));
        } else if (type === 'audio') {
          media = new Audio();
          media.onloadedmetadata = () => resolve(requestUrl);
          media.onerror = () => reject(new Error('Failed to load audio'));
        } else if (type === 'video') {
          media = document.createElement('video');
          media.preload = 'metadata';
          media.onloadedmetadata = () => resolve(requestUrl);
          media.onerror = () => reject(new Error('Failed to load video'));
        } else {
          fetch(requestUrl, { cache: 'no-store' })
            .then(res => {
              if (res.ok) resolve(requestUrl);
              else reject(new Error('Failed to load resource'));
            })
            .catch(err => reject(err));
          return;
        }
        media.src = requestUrl;
      });
    };

    const sleep = ms => {
      return new Promise(resolve => {
        setTimeout(resolve, ms);
      });
    };

    const retry = async (attempt = 0) => {
      try {
        loadedUrl.value = await attemptLoad(attempt);
        hasError.value = false;
        isLoaded.value = true;
      } catch (error) {
        if (attempt + 1 >= maxRetry) {
          hasError.value = true;
          isLoaded.value = false;
          return;
        }
        await sleep(backoff * (attempt + 1));
        await retry(attempt + 1);
      }
    };

    await retry();
  };

  return {
    isLoaded,
    hasError,
    loadedUrl,
    loadWithRetry,
  };
};
