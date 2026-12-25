# Elements.Web

## Directory URLs and sitemaps

Use a matching EBuild and Elements.Web in compiled and live mode. Rebuild after changing route settings. Both features are opt-in and independent.

Set `ESPSlashlessUrls` to `True` in the project's property group or in `esp.projectSettings` in Web.config. For `Catalog/Default.aspx`, GET and HEAD then serve `/catalog` and permanently redirect `/catalog/` to it, preserving the query string. The root remains `/`. ESP keeps the directory route for internal transfers and POST. A conflicting file route such as `Catalog.aspx` prevents publication in this mode.

During migration, also set `ESPKeepDirectoryAliases` to `True` to serve both directory forms. This avoids loops for clients that cached the previous permanent redirect. Remove this setting after verifying the transition. ESP does not inject a base element. Use root-relative URLs where a link must resolve the same way on both pages.

Register a provider during Application_Start to enable GET and HEAD at `/sitemap.xml`. A site-owned file or handler takes precedence. Use the public origin, including the scheme.

```pascal
Application.SitemapProvider := new SiteSitemap("https://example.org");
```

```pascal
SiteSitemap = public class(WebSitemapProvider)
public

  method Customize(aSitemap: not nullable WebSitemap); override;
  begin
    aSitemap.Add("/catalog/item");
    aSitemap.ExcludePage("/draft");
    aSitemap.Exclude("/staff");
  end;

end;
```

Use WebSitemapProvider directly if automatic discovery is sufficient. ESP collects unambiguous ASPX page routes without rendering pages. Review `aSitemap.Paths` for site-specific access controls, redirects and noindex rules. ExcludePage removes one page. Exclude removes the entire section. Both apply to later additions too. Supply URL-escaped canonical paths without queries or fragments. The provider runs on each request.

## Response cookies

`WebResponse.AppendCookie`, `WebResponse.SetCookie` and `WebCookieCollection.Add`
retain cookies with the same name when their paths or domains differ. Each cookie
is emitted as a separate `Set-Cookie` header, including when the response is
flushed, redirected or ended early.

```pascal
Response.AppendCookie(new WebCookie("same", Value := "root", Path := "/"));
Response.AppendCookie(new WebCookie("same", Value := "nested", Path := "/scope"));
```

This emits both `same=root; path=/` and `same=nested; path=/scope`.
Adding a cookie with the same name, path and domain replaces the earlier cookie.
Names and paths are case-sensitive; an omitted path is `/`, and domain comparison
ignores case, matching the lowercase domain used in the header. An omitted domain
remains distinct from an explicitly supplied domain.

`Response.Cookies["same"]` returns the most recently added cookie with that name.
`Count` includes distinct scopes, and `Keys` can contain repeated names. Request
cookie lookup keeps its existing behavior: when the incoming `Cookie` header
repeats a name, the last value wins.

Compatibility: the protected `ImmutableWebCookieCollection.fCookies` storage
changed from `Dictionary<String, WebCookie>` to `List<WebCookie>`. External
subclasses that access this field must adapt to the list and be rebuilt; ordinary
callers can continue using the existing collection methods and properties.

## Management navigation

Status, diagnostics and request-error pages generate credential-free navigation
and source links. When `AuthorizationToken` is configured, each management request
still requires authorization. Clients can send `Authorization: Bearer <token>`;
read-only endpoints also accept an explicitly supplied `token` query parameter.
Opening a page with that parameter does not authorize subsequent browser links.
