<%@ Application Language="Oxygene" %>
<script runat="server">
  method Application_Start(aSender: Object; aArgs: EventArgs);
  begin
    Application.SitemapProvider := new WebSitemapProvider("https://example.org");
  end;
</script>
