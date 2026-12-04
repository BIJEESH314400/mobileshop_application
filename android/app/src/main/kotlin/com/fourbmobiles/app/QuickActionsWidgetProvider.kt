package com.fourbmobiles.app

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.content.Intent
import android.widget.RemoteViews

/// Home-screen "4B Mobiles" widget (added 2026-12-04): a small list of
/// quick actions. Each row opens MainActivity with the same "route" extra
/// the long-press app shortcuts use, so Flutter handles it identically --
/// and still waits for sign-in (see AppShortcutService).
class QuickActionsWidgetProvider : AppWidgetProvider() {

    override fun onUpdate(context: Context, appWidgetManager: AppWidgetManager, appWidgetIds: IntArray) {
        for (widgetId in appWidgetIds) {
            val views = RemoteViews(context.packageName, R.layout.widget_quick_actions)
            bindAction(context, views, R.id.action_add_product, "/add-product")
            bindAction(context, views, R.id.action_sales, "/sales")
            bindAction(context, views, R.id.action_service, "/service")
            bindAction(context, views, R.id.action_reports, "/reports")
            appWidgetManager.updateAppWidget(widgetId, views)
        }
    }

    private fun bindAction(context: Context, views: RemoteViews, viewId: Int, route: String) {
        val intent = Intent(context, MainActivity::class.java).apply {
            action = "com.fourbmobiles.app.OPEN_ROUTE"
            putExtra(MainActivity.EXTRA_ROUTE, route)
            addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP)
        }
        // Distinct request code per route so each row keeps its own PendingIntent.
        val pending = PendingIntent.getActivity(
            context,
            route.hashCode(),
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        views.setOnClickPendingIntent(viewId, pending)
    }
}
