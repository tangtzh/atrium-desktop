#include "touch_gestures.h"

#include <gtest/gtest.h>

using namespace atrium;

TEST(TouchGesturesTest, TapNeedsAFingerThatStaysPut)
{
    TouchGestureDetector d;
    d.Down(7, {100, 100}, 1000);
    EXPECT_EQ(d.Up(7, {106, 103}, 1200), TouchGesture::Tap);
    EXPECT_FALSE(d.Active());

    d.Down(8, {100, 100}, 2000);
    EXPECT_EQ(d.Up(8, {130, 100}, 2200), TouchGesture::None);
}

TEST(TouchGesturesTest, SwipesNeedEnoughTravelAndADominantAxis)
{
    TouchGestureDetector d;
    d.Down(1, {200, 200}, 0);
    d.Move(1, {200, 140}, 300);
    EXPECT_EQ(d.Up(1, {200, 130}, 500), TouchGesture::SwipeUp);

    d.Down(2, {200, 200}, 1000);
    EXPECT_EQ(d.Up(2, {270, 200}, 1300), TouchGesture::SwipeRight);

    d.Down(3, {200, 200}, 2000);
    EXPECT_EQ(d.Up(3, {140, 200}, 2300), TouchGesture::SwipeLeft);

    d.Down(4, {200, 200}, 3000);
    EXPECT_EQ(d.Up(4, {200, 270}, 3300), TouchGesture::SwipeDown);

    d.Down(5, {200, 200}, 4000);
    EXPECT_EQ(d.Up(5, {250, 250}, 4300), TouchGesture::None) << "a diagonal drag is not a gesture";
}

TEST(TouchGesturesTest, ATimeoutOrAnotherFingerCancelsTheGesture)
{
    TouchGestureDetector d;
    d.Down(1, {100, 100}, 1000);
    d.Down(2, {150, 150}, 1050); // the second finger is ignored
    EXPECT_EQ(d.Up(1, {100, 30}, 2200), TouchGesture::None) << "slower than 800 ms";

    d.Down(3, {100, 100}, 3000);
    d.Cancel();
    EXPECT_EQ(d.Up(3, {100, 30}, 3100), TouchGesture::None);
    EXPECT_EQ(d.Up(3, {100, 30}, 3200), TouchGesture::None) << "a late release cannot invent a swipe";
}
