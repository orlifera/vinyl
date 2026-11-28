package app.vinyl.tv;

import android.content.Context;
import android.graphics.Color;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.KeyEvent;
import android.widget.LinearLayout;
import android.widget.TextView;

import java.util.ArrayList;
import java.util.List;

/**
 * The ☰ menu: a list of rows, ▲ ▼ to move, ◀ ▶ or OK to change. Rows are built by the
 * activity, which also does what each change means.
 */
final class SettingsPanel extends LinearLayout {
    interface Row {
        String label();
        String value();
        /** dir: -1 (◀), +1 (▶) or 0 (OK). */
        void change(int dir);
    }

    private final List<Row> rows = new ArrayList<>();
    private final List<TextView[]> views = new ArrayList<>();
    private final LinearLayout list;
    private final TextView hint;
    private int focus;
    private Theme theme = Theme.GREEN;

    SettingsPanel(Context c) {
        super(c);
        setOrientation(VERTICAL);
        setPadding(dp(36), dp(28), dp(36), dp(24));
        GradientDrawable bg = new GradientDrawable();
        bg.setColor(Color.argb(238, 13, 24, 18));
        bg.setCornerRadius(dp(20));
        setBackground(bg);

        TextView title = text(24, Color.WHITE, true);
        title.setText("Vinyl");
        addView(title, new LayoutParams(-2, -2));
        list = new LinearLayout(c);
        list.setOrientation(VERTICAL);
        LayoutParams lp = new LayoutParams(dp(560), -2);
        lp.setMargins(0, dp(16), 0, dp(14));
        addView(list, lp);
        hint = text(13, Color.argb(150, 228, 240, 226), false);
        hint.setText("▲ ▼ choose   ·   ◀ ▶ or OK change   ·   Back close");
        addView(hint, new LayoutParams(-2, -2));
    }

    void setTheme(Theme t) {
        theme = t;
        GradientDrawable bg = new GradientDrawable();
        bg.setColor(t.panel(238));
        bg.setCornerRadius(dp(20));
        setBackground(bg);
        hint.setTextColor(t.text(150));
        refresh();
    }

    void setRows(List<Row> newRows) {
        rows.clear();
        rows.addAll(newRows);
        list.removeAllViews();
        views.clear();
        for (Row r : rows) {
            LinearLayout line = new LinearLayout(getContext());
            line.setOrientation(HORIZONTAL);
            line.setPadding(dp(14), dp(9), dp(14), dp(9));
            TextView l = text(18, Color.WHITE, false), v = text(18, Color.WHITE, true);
            v.setGravity(Gravity.END);
            line.addView(l, new LayoutParams(0, -2, 1));
            line.addView(v, new LayoutParams(-2, -2));
            list.addView(line, new LayoutParams(-1, -2));
            views.add(new TextView[]{l, v});
        }
        focus = Math.min(focus, rows.size() - 1);
        refresh();
    }

    void refresh() {
        for (int i = 0; i < rows.size(); i++) {
            TextView[] tv = views.get(i);
            tv[0].setText(rows.get(i).label());
            tv[1].setText(rows.get(i).value());
            boolean f = i == focus;
            GradientDrawable d = new GradientDrawable();
            d.setCornerRadius(dp(10));
            d.setColor(f ? Color.argb(70, Color.red(theme.focus), Color.green(theme.focus), Color.blue(theme.focus)) : Color.TRANSPARENT);
            ((LinearLayout) tv[0].getParent()).setBackground(d);
            int c = f ? Color.WHITE : theme.text(200);
            tv[0].setTextColor(c);
            tv[1].setTextColor(f ? theme.accent : c);
        }
    }

    /** Returns true if the key was used. */
    boolean onKey(int keyCode) {
        switch (keyCode) {
            case KeyEvent.KEYCODE_DPAD_UP: focus = (focus + rows.size() - 1) % rows.size(); break;
            case KeyEvent.KEYCODE_DPAD_DOWN: focus = (focus + 1) % rows.size(); break;
            case KeyEvent.KEYCODE_DPAD_LEFT: rows.get(focus).change(-1); break;
            case KeyEvent.KEYCODE_DPAD_RIGHT: rows.get(focus).change(1); break;
            case KeyEvent.KEYCODE_DPAD_CENTER:
            case KeyEvent.KEYCODE_ENTER: rows.get(focus).change(0); break;
            default: return false;
        }
        refresh();
        return true;
    }

    private int dp(float v) {
        return Math.round(TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, v, getResources().getDisplayMetrics()));
    }

    private TextView text(float sp, int color, boolean bold) {
        TextView t = new TextView(getContext());
        t.setTextSize(TypedValue.COMPLEX_UNIT_SP, sp);
        t.setTextColor(color);
        t.setTypeface(bold ? Typeface.DEFAULT_BOLD : Typeface.DEFAULT);
        return t;
    }
}
