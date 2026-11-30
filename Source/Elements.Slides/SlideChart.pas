namespace RemObjects.Elements.Slides;

type
  SlideChart = assembly static class
  private
    class method ParseLiteral(aText: not nullable String): nullable JsonNode;
    begin
      {$IF TOFFEE}
      var lData := (aText as NSString).dataUsingEncoding(NSStringEncoding.UTF8StringEncoding);
      var lValue := NSJSONSerialization.JSONObjectWithData(lData) options(NSJSONReadingOptions.JSON5Allowed) error(nil);
      if not assigned(lValue) or not NSJSONSerialization.isValidJSONObject(lValue) then exit nil;
      var lJson := NSJSONSerialization.dataWithJSONObject(lValue) options(0) error(nil);
      if not assigned(lJson) then exit nil;
      exit JsonNode.TryFromString(new NSString withData(lJson) encoding(NSStringEncoding.UTF8StringEncoding));
      {$ELSE}
      try
        using lReader := new Newtonsoft.Json.JsonTextReader(new System.IO.StringReader(aText)) do begin
          lReader.DateParseHandling := Newtonsoft.Json.DateParseHandling.None;
          var lValue := Newtonsoft.Json.Linq.JToken.ReadFrom(lReader);
          if lReader.Read then exit nil;
          exit JsonNode.TryFromString(lValue.ToString(Newtonsoft.Json.Formatting.None));
        end;
      except
        on Newtonsoft.Json.JsonException do exit nil;
      end;
      {$ENDIF}
    end;

    class method Escape(aText: String): String;
    begin
      exit aText.Replace("&", "&amp;").Replace("<", "&lt;").Replace(">", "&gt;").Replace('"', "&quot;");
    end;

    class method Fill(aRow: JsonObject): String;
    begin
      var lColor := aRow["color"]:StringValue;
      if lColor in ["red", "accent"] then exit " chart-" + lColor;
      var lCategory := aRow["category"]:StringValue;
      if lCategory in ["pascal", "mainstream", "niche", "older"] then exit " chart-" + lCategory;
      if aRow["highlight"]:BooleanValue then exit " chart-accent";
      exit "";
    end;

  public
    class method Render(aTag: String): nullable String;
    begin
      if not aTag.EndsWith("/>") then exit nil;
      var lBars := aTag.StartsWith("<BarChart ");
      var lProps := new Dictionary<String,String>;
      var lPos := aTag.IndexOf(" ");
      var lLimit := length(aTag)-2;
      while lPos < lLimit do begin
        while (lPos < lLimit) and (aTag[lPos] in [' ', #9, #10, #13]) do inc(lPos);
        if lPos = lLimit then break;
        var lStart := lPos;
        while (lPos < lLimit) and ((aTag[lPos] in ['a'..'z']) or (aTag[lPos] in [':', '-'])) do inc(lPos);
        if lPos = lStart then exit nil;
        var lName := aTag.Substring(lStart, lPos-lStart);
        var lProp := "";
        if aTag[lPos] = '=' then begin
          inc(lPos);
          if aTag[lPos] <> '"' then exit nil;
          inc(lPos);
          var lEnd := aTag.IndexOf('"', lPos);
          if lEnd < lPos then exit nil;
          lProp := aTag.Substring(lPos, lEnd-lPos);
          lPos := lEnd+1;
        end;
        if (lPos < lLimit) and not (aTag[lPos] in [' ', #9, #10, #13]) then exit nil;
        if lProps.ContainsKey(lName) then exit nil;
        if lBars and not (lName in ["vertical", "signed", "unit", ":decimals", ":rows", ":reference", "reference-label", ":band"]) then exit nil;
        if not lBars and not (lName in ["class", "width", "row", ":items"]) then exit nil;
        lProps[lName] := lProp;
      end;
      var lHorizontal := lBars and not lProps.ContainsKey("vertical");
      var lLiteral := lProps[if lBars then ":rows" else ":items"];
      if not assigned(lLiteral) then exit nil;
      // JSON5 admits the deck's single-quoted strings, bare keys and trailing commas.
      var lRows := ParseLiteral(lLiteral) as nullable JsonArray;
      if not assigned(lRows) or (lRows.Count = 0) then exit nil;
      var lMax := 0.0;
      for each lItem in lRows do begin
        if not (lItem is JsonObject) then exit nil;
        var lRow := lItem as JsonObject;
        if not (lRow["label"] is JsonStringValue) then exit nil;
        if lBars then begin
          var lValue := lRow["value"];
          if not ((lValue is JsonIntegerValue) or (lValue is JsonFloatValue)) then exit nil;
          lMax := Math.Max(lMax, lValue.FloatValue);
        end;
      end;
      var lGuides := new StringBuilder;
      if lProps.ContainsKey(":reference") or lProps.ContainsKey(":band") then begin
        if not lHorizontal then exit nil;
        var lReference := Convert.TryToDouble(coalesce(lProps[":reference"], "0"));
        if not assigned(lReference) or (lReference < 0) then exit nil;
        lMax := Math.Max(lMax, lReference);
        if lMax <= 0 then exit nil;
        var lScale := 100.0 / (lMax * 1.08);
        if lProps.ContainsKey(":band") then begin
          var lBand := ParseLiteral(lProps[":band"]) as nullable JsonObject;
          if not assigned(lBand) then exit nil;
          var lFrom := lBand["from"];
          var lTo := lBand["to"];
          var lCaption := lBand["label"]:StringValue;
          if not ((lFrom is JsonFloatValue) or (lFrom is JsonIntegerValue)) or
             not ((lTo is JsonFloatValue) or (lTo is JsonIntegerValue)) then exit nil;
          if (lFrom.FloatValue < 0) or (lFrom.FloatValue > lTo.FloatValue) or (lTo.FloatValue * lScale > 100) then exit nil;
          lGuides.Append('<div class="growth-band" style="left:' + Convert.ToString(lFrom.FloatValue * lScale) + '%;width:' + Convert.ToString((lTo.FloatValue-lFrom.FloatValue) * lScale) + '%"><span>' + Escape(coalesce(lCaption, "")) + '</span></div>');
        end;
        if lProps.ContainsKey(":reference") then
          lGuides.Append('<div class="growth-reference" style="left:' + Convert.ToString(lReference * lScale) + '%"><span>' + Escape(coalesce(lProps["reference-label"], "")) + '</span></div>');
      end;
      var lClasses := if lBars then "bar-chart" else "chart-legend";
      if lHorizontal then lClasses := "bar-chart horizontal-bars";
      if not lBars then begin
        if lProps["class"] = "absolute top-0 right-0" then lClasses := lClasses + " chart-corner";
        if lProps.ContainsKey("row") then lClasses := lClasses + " chart-row";
        if lProps["width"] = "auto" then lClasses := lClasses + " chart-auto";
      end;
      var lHtml := new StringBuilder;
      lHtml.Append('<div class="' + lClasses + '">');
      if lGuides.Length > 0 then lHtml.Append('<div class="growth-guides">' + lGuides.ToString + '</div>');
      {$IF TOFFEE}
      var lFormat := new NSNumberFormatter;
      lFormat.locale := new NSLocale withLocaleIdentifier("en_GB");
      lFormat.numberStyle := NSNumberFormatterStyle.DecimalStyle;
      {$ENDIF}
      var lDecimals := Convert.TryToInt32(coalesce(lProps[":decimals"], "0"));
      if not assigned(lDecimals) or (lDecimals < 0) or (lDecimals > 10) then exit nil;
      {$IF TOFFEE}
      lFormat.minimumFractionDigits := lDecimals;
      lFormat.maximumFractionDigits := lDecimals;
      {$ENDIF}
      for each lRow: JsonObject in lRows do begin
        var lLabel := Escape(lRow["label"].StringValue);
        var lFill := Fill(lRow);
        if lBars then begin
          var lValue := lRow["value"].FloatValue;
          var lPct := if lMax > 0 then Math.Max(0.0, lValue) / lMax * (100.0 / 1.08) else 0.0;
          var lText := Escape(
            {$IF TOFFEE}lFormat.stringFromNumber(NSNumber.numberWithDouble(lValue))
            {$ELSE}lValue.ToString('N' + lDecimals.ToString, System.Globalization.CultureInfo.InvariantCulture){$ENDIF} + coalesce(lProps["unit"], ""));
          if lProps.ContainsKey("signed") and (lValue > 0) then lText := "+" + lText;
          if lHorizontal then begin
            var lNote := Escape(coalesce(lRow["note"]:StringValue, ""));
            lHtml.Append('<div class="growth-row' + lFill + '" title="' + lNote + '"><span class="growth-label">' + lLabel + '</span>');
            lHtml.Append('<div class="growth-track"><i style="width:' + Convert.ToString(lPct) + '%"></i><span>' + lText + '</span></div></div>');
            continue;
          end;
          lHtml.Append('<div class="chart-column' + lFill + '" title="' + lLabel + ': ' + lText + '"><div class="chart-plot" style="--bar-height:' + Convert.ToString(lPct) + '%">');
          if length(lFill) > 0 then lHtml.Append('<span class="chart-value">' + lText + '</span>');
          if assigned(lRow["note"]) then lHtml.Append('<span class="chart-note">' + Escape(lRow["note"].StringValue) + '</span>');
          lHtml.Append('<span class="chart-bar"></span></div><span class="chart-label">' + lLabel + '</span></div>');
        end
        else begin
          if length(lFill) = 0 then lFill := " chart-accent";
          var lShape := if assigned(lRow["category"]) then "square" else "dot";
          lHtml.Append('<div class="chart-key' + lFill + '"><i class="' + lShape + '"></i>' + lLabel + '</div>');
        end;
      end;
      exit lHtml.Append("</div>").ToString;
    end;
  end;
end.
