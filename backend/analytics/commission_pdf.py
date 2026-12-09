"""Rapports PDF des commissions CP et président (mêmes données que les APIs)."""
from io import BytesIO

from django.http import HttpResponse
from reportlab.lib import colors
from reportlab.lib.pagesizes import A4
from reportlab.lib.styles import getSampleStyleSheet
from reportlab.lib.units import mm
from reportlab.platypus import (
    Paragraph, SimpleDocTemplate, Spacer, Table, TableStyle,
)

from . import cp_financial, president

BLUE = colors.HexColor('#1A237E')


def _response(filename, title, period, blocks):
    buffer = BytesIO()
    doc = SimpleDocTemplate(
        buffer, pagesize=A4,
        leftMargin=18 * mm, rightMargin=18 * mm,
        topMargin=16 * mm, bottomMargin=16 * mm,
        title=title,
    )
    styles = getSampleStyleSheet()
    story = [
        Paragraph(title, styles['Title']),
        Paragraph(
            f"Période : {period['label']} — généré le "
            f"{cp_financial.iso(cp_financial.local_now())[:10]}",
            styles['Normal'],
        ),
        Spacer(1, 10),
    ]
    story.extend(blocks(doc, styles))
    doc.build(story)
    response = HttpResponse(buffer.getvalue(), content_type='application/pdf')
    response['Content-Disposition'] = f'attachment; filename="{filename}"'
    return response


def _table(rows, col_widths=None):
    table = Table(rows, colWidths=col_widths, repeatRows=1)
    table.setStyle(TableStyle([
        ('BACKGROUND', (0, 0), (-1, 0), colors.HexColor('#EEF3FF')),
        ('TEXTCOLOR', (0, 0), (-1, 0), BLUE),
        ('FONTNAME', (0, 0), (-1, 0), 'Helvetica-Bold'),
        ('GRID', (0, 0), (-1, -1), 0.4, colors.HexColor('#D5DCEE')),
        ('FONTSIZE', (0, 0), (-1, -1), 8),
        ('VALIGN', (0, 0), (-1, -1), 'TOP'),
        ('ROWBACKGROUNDS', (0, 1), (-1, -1),
         [colors.white, colors.HexColor('#FAFBFE')]),
    ]))
    return table


def cp_pdf(user, period):
    data = cp_financial.get_cp_financial_summary(user, period)
    sales = cp_financial.get_cp_financial_sales(user, period, page_size=100)

    def blocks(doc, styles):
        c = data['commission']
        rows = [
            ['Indicateur', 'Valeur'],
            ['Résumés générés', data['production']['generated_count']],
            ['Résumés vendus', data['sales']['sold_summaries_count']],
            ['Résumés non vendus', data['unsold']['count']],
            ['Ventes éligibles', f"{data['sales']['amount']} CDF"],
            ['Taux CP', f"{c['rate']} %"],
            ['Commission acquise', f"{c['acquired']} CDF"],
            ['Part plateforme', f"{c['platform_share']} CDF"],
            ['Déjà payée', f"{c['paid']} CDF"],
            ['Reste à payer', f"{c['remaining']} CDF"],
            ['Statut', c['status_label']],
        ]
        out = [_table(rows, [105 * mm, 60 * mm]), Spacer(1, 12)]
        out.append(Paragraph('Paiements enregistrés', styles['Heading2']))
        pay_rows = [['Date', 'Référence', 'Période', 'Montant']]
        for p in c['payments']:
            pay_rows.append([
                p['date'][:10], p['reference'] or '—',
                f"{p['period_start']} → {p['period_end']}",
                f"{p['amount']} CDF",
            ])
        if len(pay_rows) == 1:
            pay_rows.append(['Aucun paiement confirmé', '', '', ''])
        out.append(_table(pay_rows))
        out.append(Spacer(1, 12))
        out.append(Paragraph('Dernières ventes', styles['Heading2']))
        sale_rows = [['Date', 'Résumé', 'Montant', 'Commission CP']]
        for s in sales['results']:
            sale_rows.append([
                s['date'][:10], s['summary_title'],
                f"{s['amount']} CDF", f"{s['commission']} CDF",
            ])
        if len(sale_rows) == 1:
            sale_rows.append(['Aucune vente', '', '', ''])
        out.append(_table(sale_rows, [24 * mm, 80 * mm, 28 * mm, 30 * mm]))
        return out

    return _response(
        f"muhtasari-commission-cp-{period['start'].date()}.pdf",
        'Rapport de commission — Chef de Promotion',
        period, blocks,
    )


def president_pdf(user, period):
    data = president.get_president_summary(user, period)
    sales = president.get_president_sales(user, period, page_size=100)

    def blocks(doc, styles):
        c = data['commission']
        rows = [
            ['Indicateur', 'Valeur'],
            ['Université(s)', ', '.join(m['universite'] for m in data['mandates'])],
            ['CP concernés', data['cp_count']],
            ['Ventes éligibles', f"{data['sales_amount']} CDF"],
            ['Taux président', f"{c['rate']} %"],
            ['Commission acquise', f"{c['acquired']} CDF"],
            ['Déjà payée', f"{c['paid']} CDF"],
            ['Reste à payer', f"{c['remaining']} CDF"],
            ['Statut', c['status_label']],
        ]
        out = [_table(rows, [105 * mm, 60 * mm]), Spacer(1, 12)]
        out.append(Paragraph('Performance par CP', styles['Heading2']))
        cp_rows = [['CP', 'Ventes', 'Commission président']]
        for row in data['by_cp']:
            cp_rows.append([
                row['cp_name'], f"{row['sales_amount']} CDF",
                f"{row['president_commission']} CDF",
            ])
        if len(cp_rows) == 1:
            cp_rows.append(['Aucune vente', '', ''])
        out.append(_table(cp_rows, [80 * mm, 45 * mm, 45 * mm]))
        out.append(Spacer(1, 12))
        out.append(Paragraph('Paiements', styles['Heading2']))
        pay_rows = [['Date', 'Référence', 'Période', 'Montant']]
        for p in c['payments']:
            pay_rows.append([
                p['date'][:10], p['reference'] or '—',
                f"{p['period_start']} → {p['period_end']}",
                f"{p['amount']} CDF",
            ])
        if len(pay_rows) == 1:
            pay_rows.append(['Aucun paiement confirmé', '', '', ''])
        out.append(_table(pay_rows))
        out.append(Spacer(1, 12))
        out.append(Paragraph('Détail des ventes', styles['Heading2']))
        sale_rows = [['Date', 'CP', 'Résumé', 'Montant', 'Commission 10 %']]
        for s in sales['results']:
            sale_rows.append([
                s['date'][:10], s['cp_name'], s['summary_title'],
                f"{s['amount']} CDF", f"{s['commission']} CDF",
            ])
        if len(sale_rows) == 1:
            sale_rows.append(['Aucune vente', '', '', '', ''])
        out.append(_table(sale_rows, [22 * mm, 28 * mm, 55 * mm, 26 * mm, 30 * mm]))
        return out

    return _response(
        f"muhtasari-commission-president-{period['start'].date()}.pdf",
        'Rapport de commission — Président des CP',
        period, blocks,
    )
