// the game's popup made again with uikit (Prompt.java on android), for what mods are kept from (samuelle/dialog.lua).
// it's a view over unity's in the game's window. sizes are in the game's units, as in ui.confirm
#import <CoreText/CoreText.h>
#import <UIKit/UIKit.h>
#include "lauxlib.h"

static const CGFloat TOP = 128, BOTTOM = 246, GAP = 24; // around the message and under it
static const NSTimeInterval READY = 1; // before its yes takes a tap, one meant for what was there before

// a box leaning to the right, as every shape of the game
static UIBezierPath *slanted(CGSize size, CGFloat lean) {
  UIBezierPath *path = UIBezierPath.new;
  [path moveToPoint:CGPointMake(lean, 0)];
  [path addLineToPoint:CGPointMake(size.width, 0)];
  [path addLineToPoint:CGPointMake(size.width - lean, size.height)];
  [path addLineToPoint:CGPointMake(0, size.height)];
  [path closePath];
  return path;
}

// it only shows its shape while a finger is on it
@interface PhigrosppButton : UIControl
@property UILabel *label;
@end

@implementation PhigrosppButton
+ (Class)layerClass {
  return CAShapeLayer.class;
}
- (void)layoutSubviews {
  [super layoutSubviews];
  CGSize size = self.bounds.size;
  ((CAShapeLayer *)self.layer).path = slanted(size, size.height * 37.5 / 140).CGPath;
}
- (void)setHighlighted:(BOOL)on {
  [super setHighlighted:on];
  ((CAShapeLayer *)self.layer).fillColor = [UIColor colorWithWhite:1 alpha:on ? 0.08 : 0].CGColor;
}
@end

@interface PhigrosppPrompt : UIView <UITextViewDelegate>
@end

@implementation PhigrosppPrompt {
@public
  UIView *popup;
  CAShapeLayer *back; // the popup's shape
  PhigrosppButton *yes, *no;
  UIScrollView *scroll;
  UILabel *title, *message, *hint;
  UITextView *box; // nil without one
  NSArray<UILabel *> *cells;
  NSInteger columns;
  CGFloat lean, keyboard; // keyboard is where it starts, 0 without one
  UIFontDescriptor *face;
  BOOL answered, accepted;
}

- (UILabel *)label:(NSString *)text in:(UIView *)parent {
  UILabel *label = UILabel.new;
  label.text = text;
  label.textColor = UIColor.whiteColor;
  label.numberOfLines = 0;
  [parent addSubview:label];
  return label;
}

- (PhigrosppButton *)button:(NSString *)text right:(BOOL)right colour:(UIColor *)colour {
  PhigrosppButton *button = PhigrosppButton.new;
  button.highlighted = NO;
  button.label = [self label:text in:button];
  button.label.textColor = colour;
  button.label.textAlignment = right ? NSTextAlignmentRight : NSTextAlignmentLeft;
  [button addTarget:self action:@selector(answer:) forControlEvents:UIControlEventTouchUpInside];
  [popup addSubview:button];
  return button;
}

- (void)answer:(PhigrosppButton *)button {
  accepted = button == yes;
  answered = YES;
  [box resignFirstResponder];
  [self removeFromSuperview];
}

- (void)moved:(NSNotification *)note {
  CGRect frame = [self convertRect:[note.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue] fromView:nil];
  keyboard = CGRectGetMinY(frame) < self.bounds.size.height ? CGRectGetMinY(frame) : 0;
  [self setNeedsLayout];
}

- (void)textViewDidChange:(UITextView *)view {
  hint.hidden = view.hasText;
}

- (BOOL)textView:(UITextView *)view shouldChangeTextInRange:(NSRange)range replacementText:(NSString *)text {
  if (![text isEqualToString:@"\n"]) return YES;
  [view resignFirstResponder];
  return NO;
}

- (void)layoutSubviews {
  [super layoutSubviews];
  CGSize size = self.bounds.size;
  CGFloat u = MIN(size.width / 1920, size.height / 1080);
  // unity rounds the size of a text, its letters are a bit larger than ours then
  CGFloat scale = self.traitCollection.displayScale;
  UIFont * (^font)(CGFloat) = ^(CGFloat units) {
    return [UIFont fontWithDescriptor:self->face size:floor(units * u * scale) / scale * 1.008];
  };
  CGFloat y = 12 * u;
  if (message) {
    NSMutableParagraphStyle *lines = NSMutableParagraphStyle.new;
    lines.minimumLineHeight = lines.maximumLineHeight = 51 * u;
    message.attributedText = [[NSAttributedString alloc] initWithString:message.text
        attributes:@{ NSFontAttributeName : font(34), NSParagraphStyleAttributeName : lines, NSForegroundColorAttributeName : UIColor.whiteColor }];
    CGFloat height = [message sizeThatFits:CGSizeMake(1137 * u, CGFLOAT_MAX)].height;
    message.frame = CGRectMake(0, 6.5 * u, 1137 * u, height);
    y = height - 5 * u;
  }
  if (cells.count) y += GAP * u;
  for (NSInteger i = 0; i < (NSInteger)cells.count; i++) {
    // the font has no bold, a stroke of its colour thickens it as unity does
    cells[i].attributedText = [[NSAttributedString alloc] initWithString:cells[i].text
        attributes:@{ NSFontAttributeName : font(44), NSStrokeWidthAttributeName : @-4, NSForegroundColorAttributeName : UIColor.whiteColor }];
    cells[i].textAlignment = columns == 1 ? NSTextAlignmentCenter : NSTextAlignmentLeft;
    CGFloat wide = 1137 * u / columns;
    cells[i].frame = CGRectMake(i % columns * wide, y + i / columns * 64 * u, wide, 64 * u);
  }
  if (cells.count) y += (cells.count + columns - 1) / columns * 64 * u;
  if (box) {
    y += GAP * u;
    box.frame = CGRectMake(0, y, 987 * u, 172 * u);
    box.font = hint.font = font(34);
    box.textContainerInset = UIEdgeInsetsMake(12 * u, 24 * u, 12 * u, 24 * u);
    CGSize fits = [hint sizeThatFits:box.bounds.size];
    hint.frame = CGRectMake(24 * u, 12 * u, fits.width, fits.height);
    y += 172 * u;
  }
  CGFloat tail = 12 * u; // of the last line's letters, under it
  scroll.contentSize = CGSizeMake(1137 * u, y + tail);
  CGFloat shown = MIN(y, size.height - (TOP + BOTTOM) * u), height = shown + (TOP + BOTTOM) * u;
  back.shadowRadius = 8 * u;
  back.shadowOffset = CGSizeMake(0, 8 * u);
  popup.frame = CGRectMake((size.width - 1500 * u) / 2, (size.height - height) / 2, 1500 * u, height);
  back.path = slanted(popup.bounds.size, lean * u).CGPath;
  // the text box stays over the keyboard
  if (keyboard) popup.frame = CGRectOffset(popup.frame, 0, MIN(0, keyboard - CGRectGetMinY(popup.frame) - (TOP + GAP) * u - shown));
  title.font = font(52);
  title.frame = CGRectMake(256 * u, 51.5 * u, 1159 * u, 62 * u);
  scroll.frame = CGRectMake(245.5 * u, TOP * u, 1137 * u, shown + tail);
  no.frame = CGRectMake(0, height - 140 * u, 593 * u, 140 * u);
  yes.frame = CGRectMake((1500 - 593 - lean) * u, height - 140 * u, 593 * u, 140 * u);
  for (PhigrosppButton *button in no ? @[ yes, no ] : @[ yes ]) {
    button.label.font = font(36);
    button.label.frame = CGRectMake(75.6 * u, 0, (593 - 75.6 - 38) * u, 140 * u);
  }
}
@end

static PhigrosppPrompt *prompt;

static NSString *text(lua_State *L, const char *field) {
  lua_getfield(L, 1, field);
  const char *value = lua_tostring(L, -1);
  NSString *text = value ? @(value) : nil;
  lua_pop(L, 1);
  return text;
}

// prompt(options) shows it, see samuelle/dialog.lua for what they are
int l_prompt(lua_State *L) {
  luaL_checktype(L, 1, LUA_TTABLE);
  UIWindow *window = UIApplication.sharedApplication.delegate.window;
  [window endEditing:YES]; // or the game's keyboard, which a mod may have opened, takes what's typed until the box is tapped
  PhigrosppPrompt *p = prompt = [[PhigrosppPrompt alloc] initWithFrame:window.bounds];
  p.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  p.backgroundColor = [UIColor colorWithWhite:0 alpha:0.75];
  size_t length;
  lua_getfield(L, 1, "font");
  const char *font = luaL_checklstring(L, -1, &length);
  p->face = CFBridgingRelease(CTFontManagerCreateFontDescriptorFromData((__bridge CFDataRef)[NSData dataWithBytes:font length:length]));
  lua_getfield(L, 1, "lean");
  p->lean = lua_tonumber(L, -1);
  lua_getfield(L, 1, "columns");
  p->columns = lua_tointeger(L, -1);
  lua_getfield(L, 1, "danger");
  UIColor *colour = lua_toboolean(L, -1) ? [UIColor colorWithRed:0.9 green:0.27 blue:0.33 alpha:1] : UIColor.whiteColor;

  p->popup = UIView.new;
  p->back = CAShapeLayer.new;
  p->back.fillColor = [UIColor colorWithWhite:0 alpha:0.95].CGColor;
  p->back.shadowOpacity = 0.57;
  [p->popup.layer addSublayer:p->back];
  [p addSubview:p->popup];
  p->title = [p label:text(L, "title") in:p->popup];
  p->title.numberOfLines = 1;
  p->scroll = UIScrollView.new;
  p->scroll.indicatorStyle = UIScrollViewIndicatorStyleWhite;
  [p->popup addSubview:p->scroll];
  NSString *message = text(L, "message"), *cells = text(L, "cells"), *hint = text(L, "hint"), *no = text(L, "no");
  if (message) p->message = [p label:message in:p->scroll];
  NSMutableArray *labels = NSMutableArray.new;
  for (NSString *cell in [cells componentsSeparatedByString:@"\n"]) [labels addObject:[p label:cell in:p->scroll]];
  p->cells = labels;
  if (hint) {
    UITextView *box = p->box = UITextView.new;
    box.backgroundColor = [UIColor colorWithWhite:1 alpha:0.1];
    box.textColor = box.tintColor = UIColor.whiteColor;
    box.textContainer.lineFragmentPadding = 0;
    box.autocorrectionType = UITextAutocorrectionTypeNo;
    box.spellCheckingType = UITextSpellCheckingTypeNo;
    box.autocapitalizationType = UITextAutocapitalizationTypeNone;
    box.keyboardAppearance = UIKeyboardAppearanceDark;
    box.returnKeyType = UIReturnKeyDone;
    box.delegate = p;
    [p->scroll addSubview:box];
    p->hint = [p label:hint in:box];
    p->hint.alpha = 0.4;
    [NSNotificationCenter.defaultCenter addObserver:p selector:@selector(moved:) name:UIKeyboardWillChangeFrameNotification object:nil];
  }
  if (no) p->no = [p button:no right:NO colour:UIColor.whiteColor];
  PhigrosppButton *yes = p->yes = [p button:text(L, "yes") right:YES colour:colour];
  yes.enabled = NO;
  yes.alpha = 0.4;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, READY * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
    yes.enabled = YES;
    yes.alpha = 1;
    [p->scroll flashScrollIndicators]; // tells there's more to read
  });
  [window addSubview:p];
  return 0;
}

// prompted() -> whether yes was picked and what was typed, nothing until the player answers
int l_prompted(lua_State *L) {
  if (!prompt->answered) return 0;
  lua_pushboolean(L, prompt->accepted);
  lua_pushstring(L, prompt->box.text.UTF8String);
  prompt = nil;
  return 2;
}
