import { describe, expect, it } from "vitest";

import {
  extractDescriptionBlobImageUrls,
  sanitizeRouteDescriptionHtml,
  vanishedDescriptionBlobImageUrls,
} from "~/lib/sanitize-route-html";

const allowedBlobImage =
  "https://abc123.public.blob.vercel-storage.com/routes/karpaty.jpg";

describe("sanitizeRouteDescriptionHtml", () => {
  it("preserves supported rich text markup", () => {
    const result = sanitizeRouteDescriptionHtml(
      "<p>A <strong>steep</strong> trail with <em>great views</em>.</p><ul><li>Water</li></ul>",
    );

    expect(result).toContain("<p>");
    expect(result).toContain("<strong>steep</strong>");
    expect(result).toContain("<em>great views</em>");
    expect(result).toContain("<ul><li>Water</li></ul>");
  });

  it("removes scripts and unsafe event-handler attributes", () => {
    const result = sanitizeRouteDescriptionHtml(
      '<p onclick="alert(1)">Trail</p><script>alert("xss")</script><img src="https://abc123.public.blob.vercel-storage.com/a.jpg" onerror="alert(1)">',
    );

    expect(result).toContain("Trail");
    expect(result).not.toMatch(/<script\b/i);
    expect(result).not.toContain("alert(");
    expect(result).not.toMatch(/\sonclick=/i);
    expect(result).not.toMatch(/\sonerror=/i);
  });

  it("keeps allowed links and adds safe external-link attributes", () => {
    const result = sanitizeRouteDescriptionHtml(
      '<a href="https://example.com/trail">Trail details</a>',
    );

    expect(result).toContain('href="https://example.com/trail"');
    expect(result).toContain('rel="noopener noreferrer"');
    expect(result).toContain('target="_blank"');
  });

  it("removes links with unsafe schemes", () => {
    const result = sanitizeRouteDescriptionHtml(
      '<a href="javascript:alert(1)">Trail details</a>',
    );

    expect(result).toContain("Trail details");
    expect(result).not.toContain("javascript:");
  });

  it("keeps HTTPS images from Vercel Blob and strips other image sources", () => {
    const result = sanitizeRouteDescriptionHtml(
      `<img src="${allowedBlobImage}" alt="Mountain trail"><img src="https://images.example.com/trail.jpg"><img src="http://abc123.public.blob.vercel-storage.com/insecure.jpg">`,
    );

    expect(result).toContain(`src="${allowedBlobImage}"`);
    expect(result).toContain('alt="Mountain trail"');
    expect(result).not.toContain("images.example.com");
    expect(result).not.toContain("insecure.jpg");
  });
});

describe("description Blob image URL helpers", () => {
  it("extracts only allowed image URLs and removes duplicates", () => {
    const secondBlobImage =
      "https://abc123.public.blob.vercel-storage.com/routes/valley.webp";
    const html = `<img src="${allowedBlobImage}"><img src="https://evil.example/trail.jpg"><img src="${allowedBlobImage}"><img src="${secondBlobImage}">`;

    expect(extractDescriptionBlobImageUrls(html)).toEqual([
      allowedBlobImage,
      secondBlobImage,
    ]);
  });

  it("reports removed image URLs but not images that remain", () => {
    const keptImage =
      "https://abc123.public.blob.vercel-storage.com/routes/kept.jpg";
    const removedImage =
      "https://abc123.public.blob.vercel-storage.com/routes/removed.jpg";

    expect(
      vanishedDescriptionBlobImageUrls(
        `<img src="${keptImage}"><img src="${removedImage}">`,
        `<img src="${keptImage}">`,
      ),
    ).toEqual([removedImage]);
  });

  it("does not report images as removed when their order changes", () => {
    const firstImage =
      "https://abc123.public.blob.vercel-storage.com/routes/first.jpg";
    const secondImage =
      "https://abc123.public.blob.vercel-storage.com/routes/second.jpg";

    expect(
      vanishedDescriptionBlobImageUrls(
        `<img src="${firstImage}"><img src="${secondImage}">`,
        `<img src="${secondImage}"><img src="${firstImage}">`,
      ),
    ).toEqual([]);
  });
});
