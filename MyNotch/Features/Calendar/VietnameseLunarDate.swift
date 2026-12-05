import Foundation

// Adapted from baolanlequang/VietnameseLunar-ios (974b237), based on Hồ Ngọc Đức's algorithm.
// Fixed integer timezone division, preserved leap months, and returned components rather than a Gregorian Date.
/*
MIT License

Copyright (c) 2022 Lan Le

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
*/
nonisolated struct VietnameseLunarDate: Equatable {
    let day: Int
    let month: Int
    let year: Int
    let isLeapMonth: Bool

    var isVegetarianDay: Bool { day == 1 || day == 15 }

    var shortLabel: String { day == 1 ? "1/\(month)\(isLeapMonth ? "N" : "")" : "\(day)" }
    var label: String { "\(day)/\(month)/\(year)\(isLeapMonth ? " · tháng nhuận" : "")" }

    static func convert(day: Int, month: Int, year: Int) -> Self {
        let dayNumber = julianDay(day: day, month: month, year: year)
        let k = Int(floor((Double(dayNumber) - 2415021.076998695) / 29.530588853))
        var start = getNewMoonDay(k: k + 1, timeZone: 7)
        if start > dayNumber { start = getNewMoonDay(k: k, timeZone: 7) }
        var a11 = getLunarMonth11(year: year, timeZone: 7)
        var b11 = a11
        var lunarYear = year
        if a11 >= start {
            a11 = getLunarMonth11(year: year - 1, timeZone: 7)
        } else {
            lunarYear += 1
            b11 = getLunarMonth11(year: year + 1, timeZone: 7)
        }
        let diff = Int(floor(Double(start - a11) / 29))
        var lunarMonth = diff + 11
        var leap = false
        if b11 - a11 > 365 {
            let offset = getLeapMonthOffset(a11: a11, timeZone: 7)
            if diff >= offset {
                lunarMonth = diff + 10
                leap = diff == offset
            }
        }
        if lunarMonth > 12 { lunarMonth -= 12 }
        if lunarMonth >= 11 && diff < 4 { lunarYear -= 1 }
        return Self(day: dayNumber - start + 1, month: lunarMonth, year: lunarYear, isLeapMonth: leap)
    }

    private static func julianDay(day: Int, month: Int, year: Int) -> Int {
        let a = (14 - month) / 12
        let y = year + 4800 - a
        let m = month + 12 * a - 3
        return day + (153 * m + 2) / 5 + 365 * y + y / 4 - y / 100 + y / 400 - 32045
    }

    private static func getNewMoonDay(k: Int, timeZone: Int) -> Int {
        let T: Double = Double(k)/1236.85 // Time in Julian centuries from 1900 January 0.5
        let T2: Double = T * T
        let T3: Double = T2 * T
        let dr: Double = Double.pi/180.0
        let expres1: Double = 29.53058868*Double(k)
        var Jd1: Double = 2415020.75933 + expres1 + 0.0001178*T2 - 0.000000155*T3
        Jd1 = Jd1 + 0.00033*sin((166.56 + 132.87*T - 0.009173*T2)*dr) // Mean new moon
        let M: Double = 359.2242 + 29.10535608*Double(k) - 0.0000333*T2 - 0.00000347*T3 // Sun's mean anomaly
        let Mpr: Double = 306.0253 + 385.81691806*Double(k) + 0.0107306*T2 + 0.00001236*T3 // Moon's mean anomaly
        let F = 21.2964 + 390.67050646*Double(k) - 0.0016528*T2 - 0.00000239*T3 // Moon's argument of latitude
        
        var C1: Double = (0.1734 - 0.000393*T)*sin(M*dr) + 0.0021*sin(2*dr*M)
        C1 = C1 - 0.4068*sin(Mpr*dr) + 0.0161*sin(dr*2*Mpr)
        C1 = C1 - 0.0004*sin(dr*3*Mpr)
        C1 = C1 + 0.0104*sin(dr*2*F) - 0.0051*sin(dr*(M+Mpr))
        C1 = C1 - 0.0074*sin(dr*(M-Mpr)) + 0.0004*sin(dr*(2*F+M))
        C1 = C1 - 0.0004*sin(dr*(2*F-M)) - 0.0006*sin(dr*(2*F+Mpr))
        C1 = C1 + 0.0010*sin(dr*(2*F-Mpr)) + 0.0005*sin(dr*(2*Mpr+M))
        var deltat: Double = 0.0
        if (T < -11) {
            deltat = 0.001 + 0.000839*T + 0.0002261*T2 - 0.00000845*T3 - 0.000000081*T*T3
        } else {
            deltat = -0.000278 + 0.000265*T + 0.000262*T2
        }
        let JdNew = Jd1 + C1 - deltat;
        return Int(floor((JdNew + 0.5 + Double(timeZone)/24.0)))
    }
    
    private static func getSunLongitude(jdn: Int, timeZone: Int) -> Int {
        let T: Double = (Double(jdn) - 2451545.5 - Double(timeZone)/24.0) / 36525 // Time in Julian centuries from 2000-01-01 12:00:00 GMT
        let T2 = T*T
        let dr = Double.pi/180.0 // degree to radian
        let M: Double = 357.52910 + 35999.05030*T - 0.0001559*T2 - 0.00000048*T*T2 // mean anomaly, degree
        let L0 = 280.46645 + 36000.76983*T + 0.0003032*T2 // mean longitude, degree
        var DL = (1.914600 - 0.004817*T - 0.000014*T2)*sin(dr*M)
        DL = DL + (0.019993 - 0.000101*T)*sin(dr*2*M) + 0.000290*sin(dr*3*M);
        var L = L0 + DL // true longitude, degree
        L = L*dr
        L = L - Double.pi*2*floor(L/(Double.pi*2)) // Normalize to (0, 2*PI)
        return Int(floor((L / Double.pi * 6)))
    }
    
    private static func getLunarMonth11(year: Int, timeZone: Int) -> Int {
        let off = julianDay(day: 31, month: 12, year: year) - 2415021
        let k = Int(floor((Double(off) / 29.530588853)))
        var nm = getNewMoonDay(k: k, timeZone: timeZone)
        let sunLong = getSunLongitude(jdn: nm, timeZone: timeZone) // sun longitude at local midnight
        if (sunLong >= 9) {
            nm = getNewMoonDay(k: k-1, timeZone: timeZone)
        }
        return nm
    }
    
    private static func getLeapMonthOffset(a11: Int, timeZone: Int) -> Int {
        let k = Int(floor(((Double(a11) - 2415021.076998695) / 29.530588853 + 0.5)))
        var last = 0
        var i = 1 // We start with the month following lunar month 11
        var arc = getSunLongitude(jdn: getNewMoonDay(k: k+1, timeZone: timeZone), timeZone: timeZone)
        repeat {
            last = arc
            i += 1
            arc = getSunLongitude(jdn: getNewMoonDay(k: k+i, timeZone: timeZone), timeZone: timeZone)
        } while (arc != last && i < 14)
        return i-1;
    }

}
