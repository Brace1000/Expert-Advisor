//+------------------------------------------------------------------+
//|                                     AdvancedProfitEA.mq5         |
//|                        Advanced Multi-Strategy Trading System     |
//+------------------------------------------------------------------+
#property copyright "Copyright 2024"
#property version   "2.00"
#property strict

#include <Trade\Trade.mqh>
#include <Trade\PositionInfo.mqh>
#include <Trade\AccountInfo.mqh>

// Input Parameters
input group "=== Risk Management ==="
input double RiskPercent = 1.0;              // Risk per trade (% of balance)
input double MaxDailyLoss = 3.0;             // Max daily loss (% of balance)
input double MaxDailyProfit = 5.0;           // Daily profit target (%)
input int    MaxSimultaneousTrades = 3;      // Maximum open positions
input bool   UseTrailingStop = true;         // Enable trailing stop
input double TrailingStopPips = 30;          // Trailing stop distance (pips)
input double TrailingStepPips = 10;          // Trailing step (pips)

input group "=== Strategy Settings ==="
input int    MA_Fast = 10;                   // Fast MA Period
input int    MA_Slow = 30;                   // Slow MA Period
input int    RSI_Period = 14;                // RSI Period
input int    RSI_Overbought = 70;            // RSI Overbought Level
input int    RSI_Oversold = 30;              // RSI Oversold Level
input int    ATR_Period = 14;                // ATR Period for volatility
input double ATR_Multiplier = 2.0;           // ATR multiplier for SL/TP

input group "=== Trade Filters ==="
input bool   UseTrendFilter = true;          // Only trade with trend
input int    TrendMA_Period = 200;           // Trend MA Period
input bool   UseTimeFilter = true;           // Enable time filter
input int    StartHour = 8;                  // Trading start hour
input int    EndHour = 20;                   // Trading end hour
input bool   UseVolatilityFilter = true;     // Filter low volatility
input double MinATR = 0.0001;                // Minimum ATR value

input group "=== Position Management ==="
input bool   UsePartialClose = true;         // Partial close at targets
input double PartialClosePercent = 50.0;     // % to close at first target
input bool   UseBreakeven = true;            // Move SL to breakeven
input double BreakevenTriggerPips = 20;      // Pips profit to trigger BE
input double BreakevenOffsetPips = 5;        // BE offset (pips)

// Global Variables
CTrade trade;
CPositionInfo posInfo;
CAccountInfo accInfo;

int handleMA_Fast, handleMA_Slow, handleRSI, handleATR, handleTrendMA;
double dailyStartBalance;
datetime lastBarTime;
int totalTradesToday = 0;
double dailyProfitLoss = 0.0;

//+------------------------------------------------------------------+
//| Expert initialization function                                   |
//+------------------------------------------------------------------+
int OnInit()
{
   Print("========================================");
   Print("Advanced Profit EA v2.0 Initialized");
   Print("========================================");
   
   // Initialize indicators
   handleMA_Fast = iMA(_Symbol, _Period, MA_Fast, 0, MODE_SMA, PRICE_CLOSE);
   handleMA_Slow = iMA(_Symbol, _Period, MA_Slow, 0, MODE_SMA, PRICE_CLOSE);
   handleRSI = iRSI(_Symbol, _Period, RSI_Period, PRICE_CLOSE);
   handleATR = iATR(_Symbol, _Period, ATR_Period);
   handleTrendMA = iMA(_Symbol, _Period, TrendMA_Period, 0, MODE_SMA, PRICE_CLOSE);
   
   if(handleMA_Fast == INVALID_HANDLE || handleMA_Slow == INVALID_HANDLE ||
      handleRSI == INVALID_HANDLE || handleATR == INVALID_HANDLE || handleTrendMA == INVALID_HANDLE)
   {
      Print("Error initializing indicators!");
      return(INIT_FAILED);
   }
   
   dailyStartBalance = accInfo.Balance();
   lastBarTime = 0;
   
   trade.SetExpertMagicNumber(123456);
   trade.SetDeviationInPoints(10);
   trade.SetTypeFilling(ORDER_FILLING_FOK);
   
   Print("Risk per trade: ", RiskPercent, "%");
   Print("Max daily loss: ", MaxDailyLoss, "%");
   Print("Starting balance: $", dailyStartBalance);
   
   return(INIT_SUCCEEDED);
}

//+------------------------------------------------------------------+
//| Expert deinitialization function                                 |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
   IndicatorRelease(handleMA_Fast);
   IndicatorRelease(handleMA_Slow);
   IndicatorRelease(handleRSI);
   IndicatorRelease(handleATR);
   IndicatorRelease(handleTrendMA);
   
   Print("EA Stopped. Total trades today: ", totalTradesToday);
   Print("Daily P&L: $", dailyProfitLoss);
}

//+------------------------------------------------------------------+
//| Expert tick function                                             |
//+------------------------------------------------------------------+
void OnTick()
{
   // Check for new bar
   datetime currentBarTime = iTime(_Symbol, _Period, 0);
   bool isNewBar = (currentBarTime != lastBarTime);
   
   if(isNewBar)
   {
      lastBarTime = currentBarTime;
     
      // Check daily reset
      CheckDailyReset();
     
      // Check daily limits
      if(!CheckDailyLimits())
      {
         CloseAllPositions("Daily limit reached");
         return;
      }
     
      // Update trailing stops
      if(UseTrailingStop)
         ManageTrailingStops();
     
      // Manage open positions
      ManagePositions();
     
      // Check for new trade signals
      if(CountOpenPositions() < MaxSimultaneousTrades)
      {
         int signal = GetTradeSignal();
         
         if(signal == 1) // Buy signal
            OpenTrade(ORDER_TYPE_BUY);
         else if(signal == -1) // Sell signal
            OpenTrade(ORDER_TYPE_SELL);
      }
   }
}

//+------------------------------------------------------------------+
//| Get trade signal based on multiple conditions                    |
//+------------------------------------------------------------------+
int GetTradeSignal()
{
   if(UseTimeFilter && !IsWithinTradingHours())
      return 0;

   double maFast[], maSlow[], rsi[], atr[], trendMA[];
   ArraySetAsSeries(maFast, true);
   ArraySetAsSeries(maSlow, true);
   ArraySetAsSeries(rsi, true);
   ArraySetAsSeries(atr, true);
   ArraySetAsSeries(trendMA, true);

   if(CopyBuffer(handleMA_Fast, 0, 0, 2, maFast) <= 0 ||
      CopyBuffer(handleMA_Slow, 0, 0, 2, maSlow) <= 0 ||
      CopyBuffer(handleRSI, 0, 0, 1, rsi) <= 0 ||
      CopyBuffer(handleATR, 0, 0, 1, atr) <= 0 ||
      CopyBuffer(handleTrendMA, 0, 0, 1, trendMA) <= 0)
      return 0;

   if(UseVolatilityFilter && atr[0] < MinATR)
      return 0;

   double closePrice = iClose(_Symbol, _Period, 1);
   int trend = (closePrice > trendMA[0]) ? 1 : -1;

   string json =
      "{"
      "\"ma_fast\":" + DoubleToString(maFast[1], 6) + ","
      "\"ma_slow\":" + DoubleToString(maSlow[1], 6) + ","
      "\"rsi\":" + DoubleToString(rsi[0], 2) + ","
      "\"atr\":" + DoubleToString(atr[0], 6) + ","
      "\"trend\":" + IntegerToString(trend) +
      "}";

   char result[];
   char post[];
   StringToCharArray(json, post);

   string headers = "Content-Type: application/json\r\n";
   int timeout = 1000;

   int res = WebRequest(
      "POST",
      "http://127.0.0.1:8080/signal",
      headers,
      timeout,
      post,
      result,
      headers
   );

   if(res == -1)
   {
      Print("WebRequest failed: ", GetLastError());
      return 0;
   }

   string response = CharArrayToString(result);
   int signal = (int)StringToInteger(
      StringSubstr(response, StringFind(response, ":") + 1)
   );

   return signal;
}

//+------------------------------------------------------------------+
//| Open a new trade with dynamic risk management                    |
//+------------------------------------------------------------------+
void OpenTrade(ENUM_ORDER_TYPE orderType)
{
   double atr[];
   ArraySetAsSeries(atr, true);
   if(CopyBuffer(handleATR, 0, 0, 1, atr) <= 0)
      return;
   
   double price = (orderType == ORDER_TYPE_BUY) ?
                  SymbolInfoDouble(_Symbol, SYMBOL_ASK) :
                  SymbolInfoDouble(_Symbol, SYMBOL_BID);
   
   // Calculate dynamic SL/TP based on ATR
   double slDistance = atr[0] * ATR_Multiplier;
   double tpDistance = atr[0] * ATR_Multiplier * 2.0; // 2:1 Risk-Reward
   
   double sl = (orderType == ORDER_TYPE_BUY) ? price - slDistance : price + slDistance;
   double tp = (orderType == ORDER_TYPE_BUY) ? price + tpDistance : price - tpDistance;
   
   // Normalize prices
   sl = NormalizeDouble(sl, _Digits);
   tp = NormalizeDouble(tp, _Digits);
   
   // Calculate lot size based on risk
   double lotSize = CalculateLotSize(MathAbs(price - sl));
   
   if(lotSize < SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN))
   {
      Print("Calculated lot size too small: ", lotSize);
      return;
   }
   
   // Execute trade
   if(orderType == ORDER_TYPE_BUY)
   {
      if(trade.Buy(lotSize, _Symbol, price, sl, tp, "Advanced EA Buy"))
      {
         Print("BUY order opened: Lot=", lotSize, " SL=", sl, " TP=", tp, " R:R=2:1");
         totalTradesToday++;
      }
   }
   else
   {
      if(trade.Sell(lotSize, _Symbol, price, sl, tp, "Advanced EA Sell"))
      {
         Print("SELL order opened: Lot=", lotSize, " SL=", sl, " TP=", tp, " R:R=2:1");
         totalTradesToday++;
      }
   }
}

//+------------------------------------------------------------------+
//| Calculate lot size based on risk percentage                      |
//+------------------------------------------------------------------+
double CalculateLotSize(double slDistance)
{
   double riskAmount = accInfo.Balance() * RiskPercent / 100.0;
   double tickValue = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);
   double tickSize = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   
   double lotSize = riskAmount / (slDistance / tickSize * tickValue);
   
   // Apply limits
   double minLot = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double maxLot = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   double lotStep = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   
   lotSize = MathMax(minLot, MathMin(maxLot, lotSize));
   lotSize = MathFloor(lotSize / lotStep) * lotStep;
   
   return NormalizeDouble(lotSize, 2);
}

//+------------------------------------------------------------------+
//| Manage open positions (breakeven, partial close)                 |
//+------------------------------------------------------------------+
void ManagePositions()
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      if(posInfo.SelectByIndex(i))
      {
         if(posInfo.Symbol() != _Symbol || posInfo.Magic() != 123456)
            continue;
         
         double currentPrice = (posInfo.PositionType() == POSITION_TYPE_BUY) ?
                               SymbolInfoDouble(_Symbol, SYMBOL_BID) :
                               SymbolInfoDouble(_Symbol, SYMBOL_ASK);
         
         double openPrice = posInfo.PriceOpen();
         double sl = posInfo.StopLoss();
         double profitPips = 0;
         
         if(posInfo.PositionType() == POSITION_TYPE_BUY)
            profitPips = (currentPrice - openPrice) / _Point / 10;
         else
            profitPips = (openPrice - currentPrice) / _Point / 10;
         
         // Move to breakeven
         if(UseBreakeven && profitPips >= BreakevenTriggerPips)
         {
            double newSL = (posInfo.PositionType() == POSITION_TYPE_BUY) ?
                           openPrice + BreakevenOffsetPips * 10 * _Point :
                           openPrice - BreakevenOffsetPips * 10 * _Point;
           
            if((posInfo.PositionType() == POSITION_TYPE_BUY && newSL > sl) ||
               (posInfo.PositionType() == POSITION_TYPE_SELL && newSL < sl))
            {
               trade.PositionModify(posInfo.Ticket(), NormalizeDouble(newSL, _Digits), posInfo.TakeProfit());
               Print("Position moved to breakeven+", BreakevenOffsetPips);
            }
         }
         
         // Partial close at first TP
         if(UsePartialClose && profitPips >= BreakevenTriggerPips * 2)
         {
            double closeVolume = posInfo.Volume() * PartialClosePercent / 100.0;
            closeVolume = NormalizeDouble(closeVolume, 2);
           
            if(closeVolume >= SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN))
            {
               trade.PositionClosePartial(posInfo.Ticket(), closeVolume);
               Print("Partial close: ", PartialClosePercent, "% at profit");
            }
         }
      }
   }
}

//+------------------------------------------------------------------+
//| Manage trailing stops for all positions                          |
//+------------------------------------------------------------------+
void ManageTrailingStops()
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      if(posInfo.SelectByIndex(i))
      {
         if(posInfo.Symbol() != _Symbol || posInfo.Magic() != 123456)
            continue;
         
         double currentPrice = (posInfo.PositionType() == POSITION_TYPE_BUY) ?
                               SymbolInfoDouble(_Symbol, SYMBOL_BID) :
                               SymbolInfoDouble(_Symbol, SYMBOL_ASK);
         
         double openPrice = posInfo.PriceOpen();
         double sl = posInfo.StopLoss();
         double trailDistance = TrailingStopPips * 10 * _Point;
         double trailStep = TrailingStepPips * 10 * _Point;
         
         if(posInfo.PositionType() == POSITION_TYPE_BUY)
         {
            double newSL = currentPrice - trailDistance;
            if(newSL > sl + trailStep && newSL > openPrice)
            {
               trade.PositionModify(posInfo.Ticket(), NormalizeDouble(newSL, _Digits), posInfo.TakeProfit());
            }
         }
         else
         {
            double newSL = currentPrice + trailDistance;
            if(newSL < sl - trailStep && newSL < openPrice)
            {
               trade.PositionModify(posInfo.Ticket(), NormalizeDouble(newSL, _Digits), posInfo.TakeProfit());
            }
         }
      }
   }
}

//+------------------------------------------------------------------+
//| Check daily limits (max loss/profit)                             |
//+------------------------------------------------------------------+
bool CheckDailyLimits()
{
   dailyProfitLoss = accInfo.Balance() - dailyStartBalance;
   double dailyPL_Percent = (dailyProfitLoss / dailyStartBalance) * 100.0;
   
   if(dailyPL_Percent <= -MaxDailyLoss)
   {
      Print("Daily loss limit reached: ", dailyPL_Percent, "%");
      return false;
   }
   
   if(dailyPL_Percent >= MaxDailyProfit)
   {
      Print("Daily profit target reached: ", dailyPL_Percent, "%");
      return false;
   }
   
   return true;
}

//+------------------------------------------------------------------+
//| Check if new day started and reset counters                      |
//+------------------------------------------------------------------+
void CheckDailyReset()
{
   MqlDateTime currentTime;
   TimeToStruct(TimeCurrent(), currentTime);
   
   static int lastDay = -1;
   
   if(lastDay == -1)
      lastDay = currentTime.day;
   
   if(currentTime.day != lastDay)
   {
      dailyStartBalance = accInfo.Balance();
      totalTradesToday = 0;
      dailyProfitLoss = 0.0;
      lastDay = currentTime.day;
     
      Print("=== New Trading Day ===");
      Print("Starting balance: $", dailyStartBalance);
   }
}

//+------------------------------------------------------------------+
//| Check if within trading hours                                    |
//+------------------------------------------------------------------+
bool IsWithinTradingHours()
{
   MqlDateTime currentTime;
   TimeToStruct(TimeCurrent(), currentTime);
   
   return (currentTime.hour >= StartHour && currentTime.hour < EndHour);
}

//+------------------------------------------------------------------+
//| Count open positions                                             |
//+------------------------------------------------------------------+
int CountOpenPositions()
{
   int count = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      if(posInfo.SelectByIndex(i))
         if(posInfo.Symbol() == _Symbol && posInfo.Magic() == 123456)
            count++;
   }
   return count;
}

//+------------------------------------------------------------------+
//| Close all positions                                              |
//+------------------------------------------------------------------+
void CloseAllPositions(string reason)
{
   Print("Closing all positions: ", reason);
   
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      if(posInfo.SelectByIndex(i))
      {
         if(posInfo.Symbol() == _Symbol && posInfo.Magic() == 123456)
            trade.PositionClose(posInfo.Ticket());
      }
   }
}
//+------------------------------------------------------------------+