package net.practicepvp.util;

import java.util.ArrayList;
import java.util.List;
import net.kyori.adventure.text.Component;
import net.kyori.adventure.text.format.ShadowColor;
import net.kyori.adventure.text.format.TextDecoration;
import net.kyori.adventure.text.format.TextDecoration.State;
import net.kyori.adventure.text.minimessage.MiniMessage;
import net.kyori.adventure.text.minimessage.tag.resolver.Placeholder;
import net.kyori.adventure.text.minimessage.tag.resolver.TagResolver;
import net.kyori.adventure.text.minimessage.tag.resolver.TagResolver.Builder;
import net.kyori.adventure.text.serializer.plain.PlainTextComponentSerializer;

public final class Text {
    public static final MiniMessage MM = MiniMessage.miniMessage();
    public static final int SHADOW_GOLD = -12637696;
    public static final int SHADOW_GREEN = -15779313;
    public static final int SHADOW_RED = -12973558;

    private Text() {
    }

    public static Component mm(String s) {
        return MM.deserialize(flat(s == null ? "" : s));
    }

    public static Component mm(String s, TagResolver... resolvers) {
        return MM.deserialize(flat(s == null ? "" : s), resolvers);
    }

    private static final java.util.regex.Pattern GRAD = java.util.regex.Pattern.compile("<(/?)(gradient|rainbow)(?::([^>]*))?>");

    /**
     * 1.1.0: no multicolour text. Every gradient or rainbow becomes the solid colour it starts with; only the red to
     * white gradient (the Owner rank) stays.
     */
    /** Decorative symbols that read as AI-made; stripped (with the space after them) when clean visuals are on. */
    private static final java.util.regex.Pattern GLYPHS = java.util.regex.Pattern.compile("[\u25B6\u2726\u2694\u2620\u26A1\u2728\u2730\u2605\u273F\\x{1F525}\\x{1F3C6}\\x{1F4CA}\\x{1F3AC}\\x{1F916}\\x{1F3A5}\\x{1F441}\\x{1F50D}\\x{2699}\\x{1F6E1}] ?");

    static String flat(String s) {
        if (s.isEmpty() || !net.practicepvp.config.Cfg.bool(net.practicepvp.config.Opt.CLEAN_VISUALS)) {
            return s;
        }

        s = GLYPHS.matcher(s).replaceAll("");
        if (s.indexOf('<') < 0 || s.indexOf("gradient") < 0 && s.indexOf("rainbow") < 0) {
            return s;
        }

        java.util.regex.Matcher m = GRAD.matcher(s);
        StringBuilder out = new StringBuilder();
        java.util.ArrayDeque<String> open = new java.util.ArrayDeque<>();
        while (m.find()) {
            String rep;
            if (m.group(1).isEmpty()) {
                String args = m.group(3) == null ? "" : m.group(3).toLowerCase(java.util.Locale.ROOT);
                boolean keep = m.group(2).equals("gradient") && redWhite(args);
                if (keep) {
                    open.push("");
                    rep = m.group();
                } else {
                    String first = m.group(2).equals("rainbow") || args.isEmpty() ? "#E3172B" : args.split(":")[0];
                    if (!first.startsWith("#") && !first.matches("[a-z_]+")) {
                        first = "white";
                    }

                    open.push(first);
                    rep = "<" + first + ">";
                }
            } else {
                String top = open.isEmpty() ? "" : open.pop();
                rep = top.isEmpty() ? m.group() : "</" + top + ">";
            }

            m.appendReplacement(out, java.util.regex.Matcher.quoteReplacement(rep));
        }

        m.appendTail(out);
        return out.toString();
    }

    private static boolean redWhite(String args) {
        for (String c : args.split(":")) {
            String x = c.trim();
            if (!(x.equals("#e3172b") || x.equals("#ffffff") || x.equals("white") || x.equals("#ff2a3d") || x.equals("red") || x.matches("-?[0-9.]+"))) {
                return false;
            }
        }

        return !args.isEmpty();
    }

    public static Component item(String s, TagResolver... resolvers) {
        return noItalic(mm(s, resolvers));
    }

    public static Component noItalic(Component c) {
        return c.decorationIfAbsent(TextDecoration.ITALIC, State.FALSE);
    }

    public static List<Component> lore(String... lines) {
        List<Component> out = new ArrayList<>(lines.length);

        for (String line : lines) {
            out.add(item(line));
        }

        return out;
    }

    public static List<Component> lore(List<String> lines) {
        List<Component> out = new ArrayList<>(lines.size());

        for (String line : lines) {
            out.add(item(line));
        }

        return out;
    }

    public static String plain(Component c) {
        return c == null ? "" : PlainTextComponentSerializer.plainText().serialize(c);
    }

    public static String esc(String s) {
        return MM.escapeTags(s == null ? "" : s);
    }

    public static Component shadow(Component c, int argb) {
        return c.shadowColor(ShadowColor.shadowColor(argb));
    }

    public static TagResolver vars(Object... pairs) {
        if (pairs != null && pairs.length != 0) {
            Builder b = TagResolver.builder();

            for (int i = 0; i + 1 < pairs.length; i += 2) {
                String key = String.valueOf(pairs[i]);
                Object value = pairs[i + 1];
                if (value instanceof Component comp) {
                    b.resolver(Placeholder.component(key, comp));
                } else {
                    b.resolver(Placeholder.unparsed(key, String.valueOf(value)));
                }
            }

            return b.build();
        } else {
            return TagResolver.empty();
        }
    }

    public static String gradientBold(String from, String to, String text) {
        return "<b><gradient:" + from + ":" + to + ">" + text + "</gradient></b>";
    }
}
