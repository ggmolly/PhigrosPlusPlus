package phigrospp;

import android.app.Activity;
import android.app.Dialog;
import android.graphics.Canvas;
import android.graphics.ColorFilter;
import android.graphics.Paint;
import android.graphics.Path;
import android.graphics.PixelFormat;
import android.graphics.Rect;
import android.graphics.Typeface;
import android.graphics.drawable.Drawable;
import android.graphics.drawable.StateListDrawable;
import android.os.Build;
import android.text.InputType;
import android.text.TextUtils;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.View;
import android.view.Window;
import android.view.WindowManager;
import android.view.inputmethod.EditorInfo;
import android.widget.EditText;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;
import java.io.File;
import java.io.IOException;
import java.nio.file.Files;

// the game's popup made again in a window of android's (prompt.m on ios), for what mods are kept from
// (samuelle/dialog.lua). lua takes the answer once done is set. sizes are in the game's units, as in ui.confirm
public class Prompt {
  static final int WHITE = 0xFFFFFFFF, RED = 0xFFE54554;
  static final int READY = 1000; // ms before its yes takes a tap, one meant for what was there before
  static final int TOP = 132, BOTTOM = 234, GAP = 12; // around the message and under it
  public static boolean yes;
  public static String typed; // null without a text box
  public static volatile boolean done;

  final Activity activity;
  final Dialog dialog;
  final Typeface face;
  final float unit;
  EditText box;

  // refuse is null for yes alone, hint for no text box, cells (a line each) for no grid. lean is how far the game's
  // popup slants
  public static void show(Activity activity, byte[] font, String title, String message, String accept, String refuse,
      String hint, String cells, int columns, boolean danger, float lean) {
    done = false;
    activity.runOnUiThread(() -> {
      Prompt prompt = new Prompt(activity, font);
      prompt.open(prompt.content(message, hint, cells, columns), title, accept, refuse, danger, lean);
    });
  }

  Prompt(Activity activity, byte[] font) {
    this.activity = activity;
    View game = activity.getWindow().getDecorView();
    unit = Math.min(game.getWidth() / 1920f, game.getHeight() / 1080f);
    dialog = new Dialog(activity, android.R.style.Theme_Translucent_NoTitleBar_Fullscreen);
    face = face(new File(activity.getCacheDir(), "saira.ttf"), font);
  }

  static Typeface face(File file, byte[] font) {
    try {
      Files.write(file.toPath(), font);
      return Typeface.createFromFile(file);
    } catch (IOException e) { // no room left
      return Typeface.DEFAULT;
    }
  }

  int px(float units) {
    return Math.round(units * unit);
  }

  // unity rounds the size of a text, its letters are a bit larger than ours then
  <T extends TextView> T styled(T view, String text, int size, int gravity) {
    view.setText(text);
    view.setTypeface(face);
    view.setTextColor(WHITE);
    view.setTextSize(TypedValue.COMPLEX_UNIT_PX, (int) (size * unit) * 1.008f);
    view.setGravity(gravity);
    view.setIncludeFontPadding(false);
    return view;
  }

  LinearLayout.LayoutParams under(int width, int height, int gap) {
    LinearLayout.LayoutParams place = new LinearLayout.LayoutParams(width, height);
    place.topMargin = px(gap);
    return place;
  }

  LinearLayout content(String message, String hint, String cells, int columns) {
    LinearLayout content = new LinearLayout(activity);
    content.setOrientation(LinearLayout.VERTICAL);
    content.setPadding(0, px(message == null ? 20 : 0), 0, px(cells == null && hint == null ? 0 : GAP));
    if (message != null) {
      TextView text = styled(new TextView(activity), message, 34, Gravity.TOP);
      text.setLineSpacing(51 * unit - text.getPaint().getFontMetricsInt(null), 1);
      content.addView(text);
    }
    if (cells != null) {
      String[] all = cells.split("\n");
      for (int i = 0; i < all.length; i += columns) {
        LinearLayout row = new LinearLayout(activity);
        for (int k = i; k < i + columns; k++) {
          int side = columns == 1 ? Gravity.CENTER : Gravity.CENTER_VERTICAL;
          TextView cell = styled(new TextView(activity), all[k], 44, side);
          cell.setTypeface(face, Typeface.BOLD);
          row.addView(cell, px(1137f / columns), px(64));
        }
        content.addView(row, under(-1, -2, i == 0 ? GAP : 0));
      }
    }
    if (hint != null) {
      box = styled(new EditText(activity), "", 34, Gravity.TOP);
      // the keyboard learns nothing of what's typed, and stays a bar at the bottom in landscape
      box.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS);
      box.setImeOptions(EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING | EditorInfo.IME_FLAG_NO_EXTRACT_UI);
      box.setHorizontallyScrolling(false);
      box.setMaxLines(3);
      box.setHint(hint);
      box.setHintTextColor(0x66FFFFFF);
      box.setBackgroundColor(0x1AFFFFFF);
      box.setPadding(px(24), px(12), px(24), px(12));
      content.addView(box, under(px(987), px(172), GAP));
    }
    return content;
  }

  void open(View content, String title, String accept, String refuse, boolean danger, float lean) {
    FrameLayout popup = new FrameLayout(activity);
    Slanted back = new Slanted(0xF2000000, lean * unit);
    back.paint.setShadowLayer(16 * unit, 0, 8 * unit, 0x91000000);
    popup.setBackground(back);

    FrameLayout.LayoutParams head = new FrameLayout.LayoutParams(px(1159), -2);
    head.setMargins(px(256), px(43), 0, 0);
    TextView name = styled(new TextView(activity), title, 52, Gravity.TOP);
    name.setSingleLine();
    name.setEllipsize(TextUtils.TruncateAt.END);
    popup.addView(name, head);

    ScrollView scroll = new ScrollView(activity);
    scroll.setScrollbarFadingEnabled(false); // tells there's more to read
    scroll.addView(content);
    FrameLayout.LayoutParams body = new FrameLayout.LayoutParams(px(1137), -2);
    body.setMargins(px(245.5f), px(TOP), 0, px(BOTTOM));
    popup.addView(scroll, body);

    if (refuse != null) popup.addView(button(refuse, false, WHITE), side(Gravity.LEFT, 0));
    TextView ready = button(accept, true, danger ? RED : WHITE);
    popup.addView(ready, side(Gravity.RIGHT, lean));
    ready.setEnabled(false);
    ready.setAlpha(0.4f);
    ready.postDelayed(() -> {
      ready.setEnabled(true);
      ready.setAlpha(1);
    }, READY);

    FrameLayout screen = new FrameLayout(activity);
    screen.setClipChildren(false);
    screen.setBackgroundColor(0xBF000000);
    screen.addView(popup, new FrameLayout.LayoutParams(px(1500), -2, Gravity.CENTER));
    dialog.setContentView(screen);
    dialog.setCancelable(false);
    Window window = dialog.getWindow(), game = activity.getWindow();
    window.setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_ADJUST_PAN);
    window.getDecorView().setSystemUiVisibility(game.getDecorView().getSystemUiVisibility());
    if (Build.VERSION.SDK_INT >= 28) // or it stops at the camera's side
      window.getAttributes().layoutInDisplayCutoutMode = game.getAttributes().layoutInDisplayCutoutMode;
    dialog.show();
  }

  TextView button(String label, boolean accepts, int colour) {
    int side = accepts ? Gravity.RIGHT : Gravity.LEFT;
    TextView button = styled(new TextView(activity), label, 36, Gravity.CENTER_VERTICAL | side);
    button.setTextColor(colour);
    button.setPadding(px(75.6f), px(6), px(38), 0);
    StateListDrawable back = new StateListDrawable();
    back.addState(new int[] {android.R.attr.state_pressed}, new Slanted(0x14FFFFFF, 37.5f * unit));
    button.setBackground(back);
    button.setOnClickListener(view -> {
      yes = accepts;
      typed = box == null ? null : box.getText().toString();
      dialog.dismiss();
      done = true;
    });
    return button;
  }

  FrameLayout.LayoutParams side(int gravity, float margin) {
    FrameLayout.LayoutParams place = new FrameLayout.LayoutParams(px(593), px(140), Gravity.BOTTOM | gravity);
    place.rightMargin = px(margin);
    return place;
  }

  // a box leaning to the right, as every shape of the game
  static class Slanted extends Drawable {
    final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);
    final float lean;

    Slanted(int colour, float lean) {
      paint.setColor(colour);
      this.lean = lean;
    }

    @Override
    public void draw(Canvas canvas) {
      Rect r = getBounds();
      Path path = new Path();
      path.moveTo(r.left + lean, r.top);
      path.lineTo(r.right, r.top);
      path.lineTo(r.right - lean, r.bottom);
      path.lineTo(r.left, r.bottom);
      path.close();
      canvas.drawPath(path, paint);
    }

    @Override
    public void setAlpha(int alpha) {}

    @Override
    public void setColorFilter(ColorFilter filter) {}

    @Override
    public int getOpacity() {
      return PixelFormat.TRANSLUCENT;
    }
  }
}
