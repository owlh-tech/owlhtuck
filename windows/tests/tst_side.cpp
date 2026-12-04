// SideThread: work handed to a thread of its own, waited for only so long.
#include "../src/SideThread.h"

#include <QtTest>
#include <atomic>

namespace {

std::atomic<int> s_asked{ 0 };

LRESULT CALLBACK askedProc(HWND h, UINT msg, WPARAM wp, LPARAM lp)
{
    if (msg == WM_APP) { ++s_asked; return 42; }
    return DefWindowProcW(h, msg, wp, lp);
}

} // namespace

class TestSide : public QObject
{
    Q_OBJECT

private slots:
    // The usual case: done within the wait, and the caller has the result.
    void work_done_in_time_is_waited_for()
    {
        SideThread side;
        int got = 0;
        bool late = false;
        QVERIFY(side.run([&] { got = 7; }, 2000, [&] { late = true; }));
        QCOMPARE(got, 7);
        QVERIFY(!late);
    }

    // Slow work: the caller goes on, and hears of it when it is done.
    void slow_work_is_left_and_reported_late()
    {
        std::atomic<bool> done{ false }, late{ false };
        {
            SideThread side;
            QElapsedTimer t;
            t.start();
            QVERIFY(!side.run([&] { Sleep(300); done = true; }, 30, [&] { late = true; }));
            QVERIFY(t.elapsed() < 250);
            QVERIFY(!done);
            QTRY_VERIFY_WITH_TIMEOUT(late.load(), 2000);
            QVERIFY(done);
        }
    }

    void no_wait_never_waits()
    {
        std::atomic<bool> late{ false };
        SideThread side;
        QElapsedTimer t;
        t.start();
        QVERIFY(!side.run([] { Sleep(100); }, 0, [&] { late = true; }));
        QVERIFY(t.elapsed() < 80);
        QTRY_VERIFY_WITH_TIMEOUT(late.load(), 2000);
    }

    void work_runs_in_the_order_asked()
    {
        SideThread side;
        QList<int> order;
        side.run([&] { Sleep(50); order << 1; }, 0);
        side.run([&] { order << 2; }, 0);
        QVERIFY(side.run([&] { order << 3; }, -1));
        QCOMPARE(order, (QList<int>{ 1, 2, 3 }));
    }

    // What is still waiting is run before the thread ends (the AppBars give
    // their reservations back this way).
    void what_waits_is_run_on_destruction()
    {
        std::atomic<int> ran{ 0 };
        {
            SideThread side;
            side.run([&] { Sleep(50); ++ran; }, 0);
            side.run([&] { ++ran; }, 0);
        }
        QCOMPARE(ran.load(), 2);
    }

    // Explorer asks things of our windows before it answers an AppBar call:
    // the caller answers them while it waits, or neither would get on.
    void the_caller_answers_sent_messages_while_it_waits()
    {
        WNDCLASSW wc{};
        wc.lpfnWndProc = askedProc;
        wc.hInstance = GetModuleHandleW(nullptr);
        wc.lpszClassName = L"TuckSideTest";
        RegisterClassW(&wc);
        HWND mine = CreateWindowExW(0, wc.lpszClassName, nullptr, 0, 0, 0, 0, 0, HWND_MESSAGE, nullptr, wc.hInstance, nullptr);
        QVERIFY(mine);
        s_asked = 0;
        SideThread side;
        LRESULT answer = 0;
        QVERIFY(side.run([&] { answer = SendMessageW(mine, WM_APP, 0, 0); }, 2000));
        QCOMPARE(int(answer), 42);
        QCOMPARE(s_asked.load(), 1);
        // And to the end: the thread's last work may ask too.
        {
            SideThread last;
            last.run([&] { Sleep(30); SendMessageW(mine, WM_APP, 0, 0); }, 0);
        }
        QCOMPARE(s_asked.load(), 2);
        DestroyWindow(mine);
    }

    // Windows made by the work live on the thread and get their messages.
    void windows_made_there_get_their_messages()
    {
        WNDCLASSW wc{};
        wc.lpfnWndProc = askedProc;
        wc.hInstance = GetModuleHandleW(nullptr);
        wc.lpszClassName = L"TuckSideTestThere";
        RegisterClassW(&wc);
        s_asked = 0;
        SideThread side;
        HWND theirs = nullptr;
        QVERIFY(side.run([&] {
            theirs = CreateWindowExW(0, L"TuckSideTestThere", nullptr, 0, 0, 0, 0, 0, HWND_MESSAGE, nullptr,
                                     GetModuleHandleW(nullptr), nullptr);
        }, -1));
        QVERIFY(theirs);
        QCOMPARE(int(SendMessageW(theirs, WM_APP, 0, 0)), 42);
        PostMessageW(theirs, WM_APP, 0, 0);
        QTRY_COMPARE_WITH_TIMEOUT(s_asked.load(), 2, 2000);
        QVERIFY(side.run([&] { DestroyWindow(theirs); }, -1));
    }
};

QTEST_APPLESS_MAIN(TestSide)
#include "tst_side.moc"
