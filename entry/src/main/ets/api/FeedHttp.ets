import { taskpool } from '@kit.ArkTS';
import { http } from '@kit.NetworkKit';

interface FeedResponse {
  responseCode: number;
  result: string;
}

@Concurrent
async function readFeed(url: string, headers: Record<string, string>, readTimeout: number): Promise<FeedResponse> {
  const request = http.createHttp();
  try {
    const response = await request.request(url, {
      method: http.RequestMethod.GET,
      header: headers,
      connectTimeout: 10000,
      readTimeout: readTimeout
    });
    return { responseCode: response.responseCode, result: response.result as string };
  } finally {
    request.destroy();
  }
}

// Starting a NetworkKit request can block the calling thread before it returns its Promise.
export function getFeed(url: string, headers: Record<string, string>, readTimeout: number = 10000): Promise<FeedResponse> {
  return taskpool.execute<[string, Record<string, string>, number], FeedResponse>(readFeed, url, headers, readTimeout);
}
